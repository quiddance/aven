const permissions = { permissions: ["clipboardRead", "clipboardWrite"] };
let requests = 0;
async function checkContexts() {
  const contexts = await chrome.runtime.sendMessage("contexts");
  if (!contexts.tab || !contexts.worker) throw new Error("Missing extension contexts");
}
checkContexts().then(() => document.title = "aven-contexts-ready").catch(error => document.title = error.message);
document.querySelector("#request").addEventListener("click", async () => {
  try {
    const granted = await chrome.permissions.request(permissions);
    if (await chrome.permissions.contains(permissions) !== granted) throw new Error("Permission state mismatch");
    await checkContexts();
    document.title = `aven-permission-${granted ? "allowed" : "denied"}-${++requests}`;
  } catch (error) {
    document.title = "aven-permission-error: " + error.message;
  }
});

document.querySelector("#reset").addEventListener("click", async () => {
  await chrome.permissions.remove(permissions);
  document.title = "aven-permission-reset";
});
document.querySelector("#uninstall").addEventListener("click", () => {
  chrome.permissions.request({permissions: ["downloads"]});
  setTimeout(() => chrome.management.uninstallSelf({showConfirmDialog: false}), 1500);
});
