let accessPoll;
(async () => {
  const tabs = await chrome.tabs.query({active: true, currentWindow: true});
  if (tabs.length !== 1 || !(tabs[0].id > 0) || !(tabs[0].windowId > 0))
    throw new Error("Popup cannot identify the active native tab");
  const tab = tabs[0];
  const origin = new URL(document.querySelector("img").src).origin;
  if (!tab.url?.startsWith(origin + "/")) throw new Error("Site grant did not expose the current URL");
  for (const query of [{active: true, windowId: tab.windowId}, {active: true, windowId: chrome.windows.WINDOW_ID_CURRENT}]) {
    const found = await chrome.tabs.query(query);
    if (found.length !== 1 || found[0].id !== tab.id) throw new Error("Window query changed the active tab");
  }
  if ((await chrome.tabs.query({url: origin + "/foreign-profile*"})).length)
    throw new Error("Query crossed browsing profiles");
  const context = await chrome.runtime.sendMessage("tab-context");
  if (context.error || context.id !== tab.id || [context.url, context.script, context.content].some(url => url !== tab.url))
    throw new Error("Worker, script or content-script tab access failed: " + JSON.stringify(context));
  const frames = await chrome.runtime.sendMessage({type: "frame-context", tabId: tab.id});
  if (frames.error) throw new Error(frames.error);
  const badge = await chrome.action.getBadgeText({});
  document.querySelector("#status").textContent = chrome.runtime.getManifest().name;
  document.title = "aven-popup-ready-" + badge;
  let sourceHidden = false;
  accessPoll = setInterval(async () => {
    try {
      const current = await chrome.tabs.get(tab.id).catch(() => null);
      if (!current) {
        const document = await chrome.webNavigation.getFrame({documentId: frames.documentId});
        const all = await chrome.webNavigation.getAllFrames({tabId: tab.id});
        if (document || all) throw new Error("Locked source remained visible through frame APIs");
        sourceHidden = true;
        window.document.title = "aven-popup-hidden-source";
      } else if (sourceHidden) {
        clearInterval(accessPoll);
        const document = await chrome.webNavigation.getFrame({documentId: frames.documentId});
        if (!document || document.parentFrameId !== -1 || document.documentId !== frames.documentId) throw new Error("Unlock lost the source document");
        window.document.title = "aven-popup-ready-" + badge;
      }
    } catch (error) {
      clearInterval(accessPoll);
      document.title = "aven-popup-error: " + error.message;
    }
  }, 100);
})().catch(error => { document.title = "aven-popup-error: " + error.message; });
document.querySelector("#close").addEventListener("click", () => window.close());
document.querySelector("#open").addEventListener("click", async () => {
  clearInterval(accessPoll);
  try {
    for (const properties of [
      { url: "javascript:alert(1)" },
      { url: "about:blank", windowId: 123456789 },
    ]) {
      let rejected = false;
      try { await chrome.tabs.create(properties); } catch { rejected = true; }
      if (!rejected) throw new Error("Invalid tab request was accepted");
    }
    const tab = await chrome.tabs.create({ url: chrome.runtime.getURL("context.html"), active: false });
    if (!(tab.id > 0) || tab.active) throw new Error("Invalid new tab response");
    document.title = "aven-popup-created-tab";
  } catch (error) {
    document.title = "aven-popup-error: " + error.message;
  }
});
