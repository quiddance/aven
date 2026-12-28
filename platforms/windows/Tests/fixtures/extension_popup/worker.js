chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (message !== "check-local-frame" || sender.id !== chrome.runtime.id)
    return false;
  (async () => {
    const [tab] = await chrome.tabs.query({active: true, lastFocusedWindow: true});
    if (!tab?.id || tab.url !== "http://127.0.0.1:8765/index.html")
      return {};
    const current = await chrome.tabs.get(tab.id);
    if (current.url !== tab.url)
      return {};
    const frames = await chrome.webNavigation.getAllFrames({tabId: tab.id}).catch(() => null);
    return {id: tab.id, frame: frames?.some(frame => frame.parentFrameId === 0 && frame.frameId > 0)};
  })().then(reply, () => reply({}));
  return true;
});
