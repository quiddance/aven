chrome.action.setBadgeText({text: "1"});
chrome.action.onClicked.addListener(async tab => {
  // The first click has no panel configured. After the toolbar test, use
  // the next click's user gesture directly, before any other async calls.
  try {
    await chrome.sidePanel.open({tabId: tab.id, windowId: tab.windowId});
    return;
  } catch {
    if ((await chrome.sidePanel.getOptions({tabId: tab.id})).path) {
      await chrome.action.setBadgeText({tabId: tab.id, text: "FAIL"});
      return;
    }
  }
  try {
    const tabs = await chrome.tabs.query({active: true, lastFocusedWindow: true});
    const current = await chrome.tabs.get(tab.id);
    if (tabs.length !== 1 || tabs[0].id !== tab.id ||
        [tabs[0], current].some(item => item.url || item.title || item.pendingUrl || item.favIconUrl))
      throw new Error("Ungranted tab metadata was exposed");
    if ((await chrome.tabs.query({title: "*"})).length ||
        (await chrome.tabs.query({url: "http://127.0.0.1/*"})).length)
      throw new Error("Query matched ungranted tab metadata");
    await chrome.sidePanel.setOptions({
      tabId: tab.id, path: "panel.html?tab=" + tab.id, enabled: true
    });
    await chrome.sidePanel.setPanelBehavior({openPanelOnActionClick: true});
    await chrome.action.setBadgeText({tabId: tab.id, text: "OK"});
  } catch { chrome.action.setBadgeText({tabId: tab.id, text: "FAIL"}); }
});

// The guest drives one tab at a time. Pair each requested change with its
// matching event, which can arrive before the API promise resolves.
let disabling;
let closing;
chrome.runtime.onMessage.addListener((message, sender) => {
  const tabId = message.disablePanel;
  if (Number.isInteger(tabId) && sender.url === chrome.runtime.getURL("panel.html?tab=" + tabId)) {
    disabling = {tabId, request: chrome.sidePanel.setOptions({tabId, enabled: false})};
  }
});

chrome.sidePanel.onClosed.addListener(async ({tabId, path, windowId}) => {
  if (!Number.isInteger(tabId)) return;
  if (path === "panel.html?tab=" + tabId && disabling?.tabId === tabId) {
    await disabling.request;
    disabling = undefined;
    if (await chrome.action.getBadgeText({tabId}) !== "DOCK") return;
    await chrome.sidePanel.setPanelBehavior({openPanelOnActionClick: false});
    await chrome.sidePanel.setOptions({tabId, path: "panel.html?api=" + tabId, enabled: true});
    await chrome.action.setBadgeText({tabId, text: "NEXT"});
  } else if (path === "panel.html?api=" + tabId &&
             closing?.tabId === tabId && closing.windowId === windowId) {
    await closing.request;
    closing = undefined;
    await chrome.action.setBadgeText({tabId, text: "DONE"});
  }
});

chrome.sidePanel.onOpened.addListener(async ({tabId, path, windowId}) => {
  if (!Number.isInteger(tabId) || !Number.isInteger(windowId) || windowId <= 0 ||
      path !== "panel.html?api=" + tabId) return;
  try {
    await chrome.sidePanel.close({windowId});
    await chrome.action.setBadgeText({tabId, text: "FAIL"});
  } catch {
    // Only a rejected window close may advance to the matching tab close.
    closing = {tabId, windowId, request: chrome.sidePanel.close({tabId, windowId})};
    await closing.request;
  }
});
