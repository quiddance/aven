// Manual, muted qualification mode for the existing Aven smoke fixture.
function eventOnce(target, name, signal, start) {
  return new Promise((resolve, reject) => {
    signal.throwIfAborted();
    signal.addEventListener('abort', () => reject(signal.reason), {once: true});
    target.addEventListener(name, resolve, {once: true, signal});
    target.addEventListener('error', () => reject(new Error(name + ' failed')), {once: true, signal});
    start?.();
  });
}

async function seek(element, signal) {
  const before = element.currentTime;
  const target = 1;
  if (before >= target) throw new Error('Missed forward seek window');
  await eventOnce(element, 'seeked', signal, () => { element.currentTime = target; });
  const after = element.currentTime;
  if (Math.abs(after - target) > 0.15) throw new Error('Seek missed target');
  // Require a presented frame beyond the target, even for fully buffered clips.
  const presentedAt = await new Promise((resolve, reject) => {
    signal.throwIfAborted();
    let id;
    function presented(_, frame) {
      if (frame.mediaTime > target + 0.1) resolve(frame.mediaTime);
      else id = element.requestVideoFrameCallback(presented);
    }
    id = element.requestVideoFrameCallback(presented);
    signal.addEventListener('abort', () => {
      element.cancelVideoFrameCallback(id);
      reject(signal.reason);
    }, {once: true});
  });
  return {before, after, presentedAt, framesDecoded: element.webkitDecodedFrameCount ?? null,
    audioBytesDecoded: element.webkitAudioDecodedByteCount ?? null};
}

async function playSegments(signal) {
  // Exercise incremental MSE appends without remuxing or creating any media.
  const bytes = await (await fetch('/native-audio.aac', {signal})).arrayBuffer();
  const source = new MediaSource();
  const url = URL.createObjectURL(source);
  async function append() {
    await eventOnce(source, 'sourceopen', signal);
    const buffer = source.addSourceBuffer('audio/aac');
    const middle = Math.floor(bytes.byteLength / 2);
    for (const part of [bytes.slice(0, middle), bytes.slice(middle)]) {
      await eventOnce(buffer, 'updateend', signal, () => buffer.appendBuffer(part));
    }
    source.endOfStream();
  }
  async function verify(element) {
    while (element.currentTime < 1.8) {
      signal.throwIfAborted();
      if (element.error || element.ended) throw new Error('Incomplete MediaSource playback');
      await delay(50);
    }
    return {appends: 2, seconds: element.currentTime};
  }
  try {
    const [, result] = await Promise.all([append(), playClear(url, false, {signal, verify})]);
    return result;
  } finally {
    URL.revokeObjectURL(url);
  }
}

const cases = {
  'progressive-mp4-seek': signal => playClear('/native-media.mp4', true, {signal, verify: seek}),
  'progressive-adts': signal => playClear('/native-audio.aac', false, {signal}),
  'web-audio-mp4': signal => decodeAudio('/native-media.mp4', signal),
  'web-audio-adts': signal => decodeAudio('/native-audio.aac', signal),
  'mse-adts': playSegments,
  'webrtc-h264': signal => loopback('H264', signal),
  'webrtc-h264-platform': signal => loopback('H264', signal, {constrainedBaseline: false}),
  'webrtc-vp8': signal => loopback('VP8', signal),
};

export async function run(cancel, report, checks = cases, timeout = 15000) {
  for (const [name, action] of Object.entries(checks)) {
    if (cancel.aborted) return;
    const controller = new AbortController();
    const signal = AbortSignal.any([cancel, controller.signal]);
    const timer = setTimeout(() => controller.abort(new DOMException('Timed out', 'TimeoutError')), timeout);
    report(name, {status: 'running'});
    try {
      const aborted = new Promise((_, reject) => {
        signal.addEventListener('abort', () => reject(signal.reason), {once: true});
      });
      const evidence = await Promise.race([Promise.resolve().then(() => action(signal)), aborted]);
      signal.throwIfAborted();
      const released = !name.startsWith('webrtc-') || (evidence.peersClosed && evidence.tracksEnded);
      report(name, {status: released ? 'passed' : 'failed', ...evidence});
    } catch (error) {
      // Never export SDP, device details, network addresses or raw browser errors.
      report(name, {status: cancel.aborted ? 'cancelled' : 'failed', reason: signal.reason?.name ?? error.name});
    } finally {
      clearTimeout(timer);
      controller.abort();
    }
  }
}

export function install() {
  document.title = 'Aven local media checks';
  const start = document.createElement('button');
  const stop = document.createElement('button');
  const status = document.createElement('p');
  const output = document.createElement('pre');
  start.textContent = 'Run muted checks';
  stop.textContent = 'Cancel';
  stop.disabled = true;
  status.setAttribute('role', 'status');
  document.body.replaceChildren(start, stop, status, output);
  start.onclick = async () => {
    const cancel = new AbortController();
    start.disabled = true;
    stop.disabled = false;
    stop.focus();
    stop.onclick = () => cancel.abort();
    const results = {};
    const leave = () => cancel.abort();
    window.addEventListener('pagehide', leave, {once: true});
    try {
      await run(cancel.signal, (name, result) => {
        status.textContent = name + ' ' + result.status;
        results[name] = result;
        output.textContent = JSON.stringify(results, null, 2);
      });
      status.textContent = cancel.signal.aborted ? 'Cancelled' : 'Finished. Review each result below.';
    } finally {
      window.removeEventListener('pagehide', leave);
      stop.disabled = true;
      start.disabled = false;
      start.focus();
    }
  };
}
