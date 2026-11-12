chrome.action.getBadgeText({}).then(badge => {
  document.querySelector("#status").textContent = chrome.runtime.getManifest().name;
  document.title = "aven-popup-ready-" + badge;
});
document.querySelector("#close").addEventListener("click", () => window.close());
