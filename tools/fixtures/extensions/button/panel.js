// Only the per-tab resource URL contains this fixture's source tab ID.
const tabId = Number(new URLSearchParams(location.search).get("tab"));
const observer = new ResizeObserver(async () => {
  if (innerWidth < 200 || innerHeight < 160) return;
  observer.disconnect();
  const options = await chrome.sidePanel.getOptions({tabId});
  if (!options.enabled || options.path !== "panel.html?tab=" + tabId) return;
  await chrome.action.setBadgeText({tabId, text: "DOCK"});
  await chrome.runtime.sendMessage({disablePanel: tabId});
});
observer.observe(document.documentElement);
