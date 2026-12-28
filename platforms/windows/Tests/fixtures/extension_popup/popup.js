const local = "http://127.0.0.1:8765/index.html";
const permissions = {permissions: ["downloads"]};
const size = document.querySelector("#size");
const result = document.querySelector("#result");

function measure() {
  size.textContent = `${innerWidth} × ${innerHeight}`;
}
measure();
addEventListener("resize", measure);
setTimeout(() => {
  document.body.style.width = "392px";
}, 900);

document.querySelector("#check").onclick = async () => {
  const [popup, worker] = await Promise.allSettled([
    chrome.tabs.query({currentWindow: true, active: true}),
    chrome.runtime.sendMessage("check-local-frame")
  ]);
  const tab = popup.value?.[0];
  const current = popup.value?.length === 1 && tab.url === local && tab.id > 0;
  const same = current && worker.value?.id === tab.id;
  result.textContent = [
    current ? "Popup found the local tab" : "Popup tab unavailable",
    same ? "Worker matched the tab" : "Worker match unavailable",
    same && worker.value.frame ? "Nested frame found" : "Frame unavailable"
  ].join(". ");
};
document.querySelector("#request").onclick = async () => {
  try {
    const granted = await chrome.permissions.request(permissions);
    const held = await chrome.permissions.contains(permissions);
    result.textContent = granted !== held ? "Decision mismatch" : held ? "Allowed" : "Denied";
  } catch {
    result.textContent = "Permission request unavailable";
  }
};
document.querySelector("#reset").onclick = async () => {
  await chrome.permissions.remove(permissions);
  result.textContent = await chrome.permissions.contains(permissions) ? "Still allowed" : "Removed";
};
for (const mode of ["foreground", "background"]) {
  document.getElementById(mode).onclick = () => {
    chrome.tabs.create({url: local + "#" + mode, active: mode === "foreground"});
    window.close();
  };
}
