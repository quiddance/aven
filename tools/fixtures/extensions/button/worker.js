chrome.action.setBadgeText({text: "1"});
chrome.action.onClicked.addListener(async tab => {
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

chrome.runtime.onMessage.addListener((message, sender) => {
  const tabId = message.disablePanel;
  if (Number.isInteger(tabId) && sender.url === chrome.runtime.getURL("panel.html?tab=" + tabId)) {
    chrome.sidePanel.setOptions({tabId, enabled: false});
  }
});
