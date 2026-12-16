// Run with playwright-core installed and Chrome available.
import { chromium } from "playwright-core";
import assert from "node:assert/strict";
import { fileURLToPath } from "node:url";
const browser = await chromium.launch({channel:"chrome", headless:true});
try {
  for (const [host, wrapper, attrs] of [
    ["mail.google.com", 'div role="dialog"', 'role="textbox" g_editable="true"'],
    ["app.slack.com", "footer", 'class="ql-editor"'],
    ["web.whatsapp.com", "footer", 'role="textbox"'],
    ["web.telegram.org", "footer", 'id="editable-message-text"']
  ]) {
    const page = await browser.newPage();
    const mail = host === "mail.google.com";
    await page.route("**/*", route => route.fulfill({contentType:"text/html",body:
      '<'+wrapper+'><div contenteditable="true" '+attrs+'></div><button>Send</button></'+wrapper.split(" ")[0]+'>'}));
    await page.goto("https://"+host);
    await page.evaluate(() => {
      window.chrome.storage = {local:{get:(_,cb)=>cb({stealthMode:false})},onChanged:{addListener(){}}};
      window.sent = 0;
      document.addEventListener("keydown",e=>{if(e.key==="Enter"){window.sent++;e.preventDefault()}});
      document.querySelector("button").onclick=()=>window.sent++;
      const attach = Element.prototype.attachShadow;
      Element.prototype.attachShadow = function(){return attach.call(this,{mode:"open"})};
    });
    for (const file of ["shared/review.js","review-panel.js"]) {
      await page.addScriptTag({path:fileURLToPath(new URL("../"+file,import.meta.url))});
    }
    const field=page.locator("[contenteditable=true]");
    await field.fill("yooo Raven you fuck ass bictch");
    if(mail) await field.evaluate(el=>el.insertAdjacentHTML("beforeend",'<div class="gmail_signature">Alex</div>'));
    await field.press(mail?"Control+Enter":"Enter");
    await page.locator("button").first().click({timeout:2500});
    assert.equal(await page.evaluate(()=>window.sent),0);
    await page.getByText("Replace draft",{exact:true}).click({timeout:2500});
    assert.equal((await field.innerText()).trim().replace(/\n+/g,"\n"),mail?"yooo Raven\nAlex":"yooo Raven");
    if (mail) assert.equal(await field.locator(".gmail_signature").innerText(), "Alex");
    await field.fill("i dont see teh pr");
    await field.press("Enter");
    assert.equal(await page.evaluate(()=>window.sent),1);
    console.log(host,"passed");
    await page.close();
  }
} finally {await browser.close()}
