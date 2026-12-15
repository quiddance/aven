// Explicit item selections only. Preview collection never invokes this script.
R"aven_open(
((expected, address) => {
  if (location.href !== expected) return false;
  const target = new URL(address);
  if (target.protocol !== 'https:' || target.origin !== location.origin ||
      target.username || target.password) return false;
  if (target.href === expected) return true;
  const visible = node => node.getClientRects().length > 0 &&
      getComputedStyle(node).visibility === 'visible' &&
      !node.closest('[hidden],[inert],[aria-hidden="true"],[aria-disabled="true"],[role="menu"]');
  const baseTarget = document.querySelector('base[target]')?.target;
  if (target.hash && target.href.split('#')[0] === expected.split('#')[0]) {
    // Let Gmail open a rendered conversation in its current list context.
    // A legacy thread fragment can send Gmail through its loading screen.
    if (target.hostname === 'mail.google.com') {
      const thread = target.hash.match(/^#(?:inbox|starred)\/([A-Za-z0-9_-]{1,256})$/)?.[1];
      if (!thread) return false;
      const candidates = document.querySelectorAll(
          '[data-legacy-thread-id],a[href*="#inbox/"],a[href*="#starred/"]');
      for (const node of Array.from(candidates).slice(0, 500)) {
        const row = node.closest('tr,[role="row"]');
        if (!row || !(node instanceof HTMLElement) || !visible(row) || !visible(node) ||
            node.closest('nav,article,[role="navigation"],button,input,select,textarea,label,[role="button"],[role="checkbox"],[role="menuitem"],[contenteditable="true"]')) continue;
        const link = node.closest('a');
        if (link) {
          if (!(link instanceof HTMLAnchorElement) || link.hasAttribute('download') ||
              (link.target || baseTarget || '_self').toLowerCase() !== '_self' ||
              link.href !== target.href) continue;
        } else if (node.getAttribute('data-legacy-thread-id') !== thread) {
          continue;
        }
        node.click();
        return true;
      }
    }
    location.hash = target.hash;
    return true;
  }
  // Let the service handle its own client-side routing. Never guess by title.
  for (const link of Array.from(document.links).slice(0, 5000)) {
    if (!(link instanceof HTMLAnchorElement) || link.hasAttribute('download') ||
        (link.target || baseTarget || '_self').toLowerCase() !== '_self') continue;
    let url;
    try { url = new URL(link.href); } catch { continue; }
    if (url.origin !== target.origin || url.username || url.password) continue;
    if (url.hostname.endsWith('.google.com') && !url.searchParams.has('authuser') &&
        target.searchParams.has('authuser')) {
      url.searchParams.set('authuser', target.searchParams.get('authuser'));
    }
    if (['app.fastmail.com', 'app.beta.fastmail.com'].includes(url.hostname) &&
        !url.searchParams.has('u') && target.searchParams.has('u')) {
      url.searchParams.set('u', target.searchParams.get('u'));
    }
    if (url.href !== target.href || !visible(link)) continue;
    link.click();
    return true;
  }
  // Some list views expose item IDs instead of anchors. Match only the
  // service's own visible row and never dispatch to a child action button.
  const host = target.hostname, path = target.pathname;
  let selector, attribute, id;
  if (host === 'calendar.google.com' && path.includes('/r/eventedit/')) {
    selector = '[data-eventid]';
    attribute = 'data-eventid';
    id = path.split('/r/eventedit/')[1];
  } else if (host === 'docs.google.com' || host === 'drive.google.com') {
    selector = '[role="row"][data-id]';
    attribute = 'data-id';
    id = path.match(/^\/(?:file|document|presentation|spreadsheets)\/d\/([a-zA-Z0-9_-]{15,})\//)?.[1];
  } else if (/^outlook\.(live|office|office365)\.com$/.test(host) || /^\/owa\//i.test(path)) {
    const legacy = /^\/owa\//i.test(path);
    const calendar = legacy ? target.searchParams.get('path') === '/calendar/item' : path.startsWith('/calendar/');
    selector = calendar ? '[data-eventid],[data-calendaritem-id],[role="option"][data-itemid]' :
        '[role="option"][data-convid],[role="option"][data-itemid],[role="row"][data-itemid],[role="listitem"][data-itemid],tr[data-itemid]';
    id = legacy ? target.searchParams.get('itemid') :
        path.match(/\/(?:inbox\/id|item|deeplink\/read)\/([^/]+)$/)?.[1];
  }
  if (!selector || !id) return false;
  if (!/^\/owa\//i.test(path)) {
    try { id = decodeURIComponent(id); } catch { return false; }
  }
  for (const row of Array.from(document.querySelectorAll(selector)).slice(0, 500)) {
    const key = attribute ? row.getAttribute(attribute) : row.getAttribute('data-itemid') ||
        row.getAttribute('data-eventid') || row.getAttribute('data-calendaritem-id') || row.getAttribute('data-convid');
    if (key !== id || !visible(row) || row.closest('a,button,input,form,[role="menuitem"]')) continue;
    row.click();
    return true;
  }
  return false;
})
)aven_open"
