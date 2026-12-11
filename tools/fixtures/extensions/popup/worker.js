chrome.action.setBadgeText({text: "7"});
chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (message !== "contexts") return false;
  chrome.runtime.getContexts({}).then(contexts => {
    reply({ tab: contexts.some(context => context.contextType === "TAB" &&
      context.documentUrl === chrome.runtime.getURL("context.html")),
      worker: contexts.some(context => context.contextType === "BACKGROUND") });
  });
  return true;
});

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (message !== "tab-context") return false;
  (async () => {
    const tabs = await chrome.tabs.query({active: true, lastFocusedWindow: true});
    if (tabs.length !== 1) throw new Error("Worker did not find one active tab");
    const tab = await chrome.tabs.get(tabs[0].id);
    const script = await chrome.scripting.executeScript({target: {tabId: tab.id}, func: () => location.href});
    const content = await chrome.tabs.sendMessage(tab.id, "page-context", {frameId: 0});
    reply({id: tab.id, url: tab.url, script: script[0].result, content: content.url});
  })().catch(error => reply({error: error.message}));
  return true;
});

const frameEvents = new Map();
for (const name of ["onCommitted", "onDOMContentLoaded", "onCompleted"]) {
  chrome.webNavigation[name].addListener(details => {
    if (!details.url.includes("/extension-login?replacement=")) return;
    const key = `${details.tabId}:${details.frameId}`;
    const events = frameEvents.get(key) || [];
    events.push({name, documentId: details.documentId});
    frameEvents.set(key, events);
  });
}

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (message?.type !== "frame-context") return false;
  (async () => {
    const tabId = message.tabId;
    const frames = await chrome.webNavigation.getAllFrames({tabId});
    if (frames?.length !== 3) throw new Error(`Expected three navigable frames, got ${frames?.length}`);
    const children = frames.filter(frame => frame.parentFrameId === 0);
    if (children.length !== 2) throw new Error("Missing login frame parent identities");
    const cross = children.find(frame => new URL(frame.url).hostname === "localhost");
    if (!cross || cross.processId === frames.find(frame => frame.frameId === 0).processId)
      throw new Error("Cross-site fixture did not use a separate renderer");
    for (const frame of children) {
      const found = await chrome.webNavigation.getFrame({tabId, frameId: frame.frameId});
      if (found?.documentId !== frame.documentId || found?.url !== frame.url)
        throw new Error("Frame lookup lost its document identity");
      let form;
      for (let attempt = 0; attempt < 50; attempt++) {
        form = await chrome.tabs.sendMessage(tabId, "form-context", {frameId: frame.frameId});
        if (form.fields.length === 2) break;
        await new Promise(resolve => setTimeout(resolve, 100));
      }
      if (form.url !== frame.url || form.fields.join(",") !== "username,current-password")
        throw new Error("The content script could not see dynamic login inputs");
      const [script] = await chrome.scripting.executeScript({
        target: {tabId, frameIds: [frame.frameId]},
        func: () => document.querySelectorAll("input").length
      });
      if (script.frameId !== frame.frameId || script.documentId !== frame.documentId || script.result !== 2)
        throw new Error("Frame-targeted injection lost its document or login fields");
    }
    const key = `${tabId}:${cross.frameId}`;
    frameEvents.delete(key);
    await chrome.scripting.executeScript({
      target: {tabId},
      func: () => { document.getElementById("cross").src += `?replacement=${Date.now()}`; }
    });
    for (let attempt = 0; attempt < 50 && frameEvents.get(key)?.length !== 3; attempt++)
      await new Promise(resolve => setTimeout(resolve, 100));
    const events = frameEvents.get(key) || [];
    const replacement = await chrome.webNavigation.getFrame({tabId, frameId: cross.frameId});
    if (events.map(event => event.name).join(",") !== "onCommitted,onDOMContentLoaded,onCompleted" ||
        !replacement?.documentId || replacement.documentId === cross.documentId ||
        events.some(event => event.documentId !== replacement.documentId))
      throw new Error("Frame replacement did not report its ordered navigation lifecycle");
    const retired = await chrome.webNavigation.getFrame({documentId: cross.documentId});
    if (retired) throw new Error("Retired frame document remained addressable");
    frameEvents.delete(key);
    reply({passed: true, documentId: frames.find(frame => frame.frameId === 0).documentId});
  })().catch(error => reply({error: error.message}));
  return true;
});
