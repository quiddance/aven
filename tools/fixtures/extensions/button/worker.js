chrome.action.setBadgeText({text: "1"});
chrome.action.onClicked.addListener(tab => {
  chrome.action.setBadgeText({tabId: tab.id, text: "OK"});
});
