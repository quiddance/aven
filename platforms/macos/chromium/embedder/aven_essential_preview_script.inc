// Aven-authored read-only DOM adapter. No requests, cookie access or page actions.
R"aven_essential(
(() => {
  const clean = (text, limit = 280) => String(text || '').replace(/\s+/g, ' ').trim().slice(0, limit);
  const visible = node => node.getClientRects().length > 0 && getComputedStyle(node).visibility !== 'hidden' && !node.closest('[hidden],[aria-hidden="true"]');
  const items = [], seen = new Set();
  const flags = node => {
    const times = Array.from(node.querySelectorAll('time[datetime]')).map(time => Date.parse(time.dateTime)).filter(Number.isFinite);
    const label = node.getAttribute('aria-label') || '';
    let unread = null;
    if (node.getAttribute('data-is-unread') === 'true' || node.getAttribute('data-isread') === 'false') unread = true;
    else if (node.getAttribute('data-is-unread') === 'false' || node.getAttribute('data-isread') === 'true') unread = false;
    else if (/(?:^|,\s*)unread(?: message)?(?:,|:|$)/i.test(label)) unread = true;
    else if (/(?:^|,\s*)read(?: message)?(?:,|:|$)/i.test(label)) unread = false;
    return {
      unread,
      starred: !!node.querySelector('[aria-label="Starred"],[aria-label="Flagged"],[data-is-starred="true"]'),
      closed: !!node.querySelector('[aria-label="Closed issue"],[aria-label="Closed pull request"],[aria-label="Merged pull request"],[aria-label="Closed"],[aria-label="Merged"],[data-state="closed"],[data-state="merged"]') || ['closed', 'merged'].includes(node.getAttribute('data-state')),
      startsAt: times[0] ?? null, endsAt: times[1] ?? null
    };
  };
  const add = (address, title, detail = '', metadata = {}) => {
    try {
      const url = new URL(address, location.href);
      if (url.protocol !== 'https:' || url.username || url.password || url.href.length > 8192 || seen.has(url.href)) return;
      title = clean(title, 180);
      if (!title || items.length >= 200) return;
      seen.add(url.href);
      items.push({url: url.href, title, detail: clean(detail), ...metadata});
    } catch {}
  };
  const label = node => clean(node.getAttribute('aria-label') || node.innerText || node.getAttribute('title'), 180);
  const gmail = location.hostname === 'mail.google.com';
  if (gmail) {
    // Gmail also exposes labels and menu controls as links. Only message
    // rows can supply a thread, and the ID often lives on the subject span.
    const view = new URL(location.href).hash.startsWith('#starred') ? 'starred' : 'inbox';
    for (const node of Array.from(document.querySelectorAll('[data-legacy-thread-id],a[href*="#inbox/"],a[href*="#starred/"]')).slice(0, 500)) {
      const row = node.closest('tr,[role="row"]');
      if (!row || !visible(row) || !visible(node) || row.closest('nav,[role="navigation"],[role="menu"],article')) continue;
      let id = node.getAttribute('data-legacy-thread-id');
      if (!id && node.matches('a[href]')) {
        try {
          const link = new URL(node.getAttribute('href'), location.href);
          const current = new URL(location.href);
          if (link.origin !== current.origin || link.pathname !== current.pathname || link.search !== current.search) continue;
          id = link.hash.match(/^#(?:inbox|starred)\/([A-Za-z0-9_-]{1,256})$/)?.[1];
        } catch { continue; }
      } else if (!/^[a-f0-9]{1,64}$/i.test(id || '')) continue;
      if (!id) continue;
      const subject = row.querySelector('[data-thread-id],[data-legacy-thread-id]') ||
          row.querySelector('[role="link"]') || node;
      const sender = row.querySelector('[email]');
      const metadata = flags(row);
      if (metadata.unread === null && row.matches('.zE')) metadata.unread = true;
      if (metadata.unread === null && row.matches('.yO')) metadata.unread = false;
      add(location.href.split('#')[0] + '#' + view + '/' + id,
          subject.innerText || subject.textContent, sender && visible(sender) ? sender.innerText : '', metadata);
    }
  }
  if (location.hostname === 'calendar.google.com') {
    for (const row of Array.from(document.querySelectorAll('[data-eventid]')).slice(0, 100)) {
      const id = row.getAttribute('data-eventid');
      if (!visible(row) || !id || id.length > 1024) continue;
      const url = new URL(location.href);
      url.pathname = url.pathname.replace(/\/r\/.*$/, '/r/eventedit/' + encodeURIComponent(id));
      add(url.href, label(row), '', flags(row));
    }
  }
  if (location.hostname === 'docs.google.com' || location.hostname === 'drive.google.com') {
    for (const row of Array.from(document.querySelectorAll('[role="row"][data-id]')).slice(0, 100)) {
      const id = row.getAttribute('data-id');
      if (!visible(row) || !/^[a-zA-Z0-9_-]{15,}$/.test(id || '')) continue;
      const kind = location.pathname.startsWith('/spreadsheets') ? 'spreadsheets' : location.pathname.startsWith('/presentation') ? 'presentation' : 'document';
      const url = location.hostname === 'drive.google.com' ? 'https://drive.google.com/file/d/' + id + '/view' : 'https://docs.google.com/' + kind + '/d/' + id + '/edit';
      add(url, label(row));
    }
  }
  const legacyOutlook = /^\/owa(?:\/|$)/i.test(location.pathname);
  if (/^outlook\.(live|office|office365)\.com$/.test(location.hostname) || legacyOutlook) {
    const calendar = /calendar/i.test(location.pathname + (new URL(location.href).hash || ''));
    const selector = calendar
      ? '[data-eventid],[data-calendaritem-id],button[data-itemid],[role="button"][data-itemid],[role="option"][data-itemid]'
      : '[role="option"][data-convid],[role="option"][data-itemid],[role="row"][data-itemid],[role="listitem"][data-itemid],tr[data-itemid]';
    for (const row of Array.from(document.querySelectorAll(selector)).slice(0, 100)) {
      if (!visible(row)) continue;
      const id = row.getAttribute('data-itemid') || row.getAttribute('data-eventid') || row.getAttribute('data-calendaritem-id') || row.getAttribute('data-convid');
      if (!id || id.length > 2048) continue;
      const url = new URL(location.href);
      if (legacyOutlook) {
        url.pathname = '/owa/'; url.search = ''; url.hash = '';
        url.searchParams.set('itemid', id); url.searchParams.set('exvsurl', '1');
        url.searchParams.set('path', calendar ? '/calendar/item' : '/mail/deeplink/read');
      } else {
        const prefix = calendar ? '/calendar/item/' : '/mail/inbox/id/';
        url.pathname = prefix + encodeURIComponent(id); url.hash = ''; url.search = '';
      }
      add(url.href, label(row), '', flags(row));
    }
  }
  const fastmail = ['app.fastmail.com', 'app.beta.fastmail.com'].includes(location.hostname);
  if (fastmail) {
    const current = new URL(location.href);
    for (const link of Array.from(document.querySelectorAll('a.u-list-link[href],.v-MailboxItem a[href],[role="row"] a[href],[role="listitem"] a[href],a[role="row"][href]')).slice(0, 5000)) {
      if (!visible(link)) continue;
      try {
        const url = new URL(link.href, location.href);
        if (url.origin !== current.origin || !/^\/mail\/Inbox\/[A-Z][A-Za-z0-9_-]{7,}(?:\.[A-Z][A-Za-z0-9_-]{7,})?\/?$/.test(url.pathname)) continue;
        const accounts = url.searchParams.getAll('u'), active = current.searchParams.getAll('u');
        if (accounts.length > 1 || active.length > 1 || (accounts.length && active.length && accounts[0] !== active[0])) continue;
        if (!accounts.length && active.length) url.searchParams.set('u', active[0]);
        const row = link.closest('.v-MailboxItem,[role="row"],[role="listitem"],li') || link;
        const metadata = flags(row);
        if (metadata.unread === null && (row.matches('.is-unread,.v-MailboxItem-unread') ||
            Array.from(row.querySelectorAll('.v-MailboxItem-unread,[aria-label="Unread"]')).some(visible))) metadata.unread = true;
        if (metadata.unread === null && row.matches('.is-read')) metadata.unread = false;
        add(url.href, label(link), '', metadata);
      } catch {}
    }
  }
  const konturTalk = location.hostname === 'ktalk.ru' || location.hostname.endsWith('.ktalk.ru');
  if (konturTalk) {
    // The recent/favorite rooms are call history, not the connected calendar.
    const schedule = document.querySelector('[aria-label="Meetings (today)"]');
    for (const link of Array.from(schedule?.querySelectorAll('a[href]') || []).slice(0, 5000)) {
      if (!visible(link)) continue;
      const row = link.closest('article,[role="listitem"],li') || link;
      add(link.href, label(link), row === link ? '' : clean(row.innerText), flags(row));
    }
  }
  if (location.hostname === 'github.com' || location.hostname === 'www.github.com') {
    const main = document.querySelector('main');
    const work = address => /^\/[^/]+\/[^/]+\/(pull|issues)\/\d+(?:\/|$)/.test(address.pathname);
    for (const link of Array.from(main?.querySelectorAll('h3 a[href],[role="heading"][aria-level="3"] a[href]') || []).slice(0, 200)) {
      if (!visible(link)) continue;
      try {
        const url = new URL(link.href, location.href);
        if (url.origin === new URL(location.href).origin && work(url)) add(url.href, label(link), '', flags(link));
      } catch {}
    }
    const current = new URL(location.href), page = Number(current.searchParams.get('p') || '1');
    for (const link of Array.from(main?.querySelectorAll('a[href]') || []).slice(0, 5000)) {
      if (!visible(link)) continue;
      try {
        const url = new URL(link.href, location.href);
        if (url.origin === current.origin && url.pathname === current.pathname &&
            url.searchParams.get('q') === current.searchParams.get('q') &&
            url.searchParams.get('type') === current.searchParams.get('type') &&
            Number(url.searchParams.get('p')) === page + 1) add(url.href, label(link));
      } catch {}
    }
  }
  for (const link of Array.from(document.querySelectorAll('a[href]')).slice(0, 5000)) {
    if (gmail || konturTalk || fastmail || !visible(link)) continue;
    const row = link.closest('[role="row"],tr,article,[role="listitem"],li');
    const title = label(link);
    const detail = row ? clean(row.innerText).replace(title, '').trim() : '';
    add(link.href, title, detail, flags(row || link));
  }
  const media = navigator.mediaSession?.metadata;
  const password = Array.from(document.querySelectorAll('input[type="password"]')).some(visible);
  const accountControl = selector => Array.from(document.querySelectorAll(selector)).find(node =>
    !node.closest('main,article,[role="main"],.markdown-body') && node.closest('header,nav,aside,[role="navigation"],[role="banner"]'));
  const accountID = node => clean(node?.getAttribute('data-user-id') || node?.getAttribute('data-account-id'), 256);
  const host = location.hostname.toLowerCase();
  let identity = '';
  if (host === 'github.com' || host === 'www.github.com') {
    identity = clean(document.head?.querySelector('meta[name="user-login"]')?.content, 256).toLowerCase();
  } else if (host === 'linear.app' || host === 'www.linear.app') {
    identity = accountID(accountControl('[data-user-id][aria-haspopup="menu"],[data-account-id][aria-haspopup="menu"]'));
  } else {
    const gitlab = host === 'gitlab.com' || host === 'www.gitlab.com';
    const jira = host.endsWith('.atlassian.net');
    const selector = jira ? 'button[aria-label="Your profile"],button[aria-label="Profile and settings"]' : gitlab ? '[data-testid="user-menu-toggle"]' : '[data-testid="user-menu-toggle"],button[aria-label="Your profile"],button[aria-label="Profile and settings"]';
    const control = accountControl(selector);
    identity = accountID(control);
    if (!identity && !jira) {
      const profile = accountControl('a[data-testid="user-menu-profile"][href]');
      if (profile) {
        try {
          const target = new URL(profile.href, location.href);
          if (target.hostname === host && /^\/[A-Za-z0-9_.-]+\/?$/.test(target.pathname)) identity = target.pathname.replace(/\/$/, '');
        } catch {}
      }
    }
  }
  const account = !password && identity ? host.replace(/^www\./, '') + ':' + identity : null;
  const signedIn = !!account;
  return JSON.stringify({
    url: location.href, title: clean(document.title, 180), signedOut: password, signedIn, account,
    items, mediaTitle: media ? clean(media.title, 180) : null,
    mediaArtist: media ? clean(media.artist, 180) : null
  });
})()
)aven_essential"
