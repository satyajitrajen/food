(() => {
  const key = location.hash.slice(1);
  const message = document.getElementById('pickup-status');
  const list = document.getElementById('pickup-tokens');
  let fingerprint;
  let pending;
  let timer;
  let ended = false;

  function show(text, tokens = []) {
    message.textContent = text;
    const next = tokens.join(',');
    if (fingerprint === next) return;
    fingerprint = next;
    list.replaceChildren(...tokens.map(token => {
      const item = document.createElement('li');
      item.textContent = token;
      return item;
    }));
  }

  async function refresh() {
    if (document.hidden || ended || pending) return;
    const request = new AbortController();
    pending = request;
    const timeout = setTimeout(() => request.abort(), 4000);
    try {
      const response = await fetch('/pickup/state', {
        headers: { Authorization: `Bearer ${key}` },
        credentials: 'omit',
        cache: 'no-store',
        signal: request.signal
      });
      if (response.status === 401) {
        ended = true;
        show('Display link expired. Ask the counter for a new link.');
        return;
      }
      if (!response.ok) throw new Error('board unavailable');
      const {tokens} = await response.json();
      if (document.hidden || request.signal.aborted) return;
      if (!Array.isArray(tokens) || tokens.some(token => typeof token !== 'string' || !/^ORD-\d+$/.test(token))) {
        throw new Error('invalid board');
      }
      show(tokens.length ? 'Please collect these orders at the counter.' : 'No orders ready yet.', tokens);
    } catch (_) {
      if (!document.hidden) show('Live updates unavailable. Please check at the counter.');
    } finally {
      clearTimeout(timeout);
      pending = undefined;
      if (!ended && !document.hidden) timer = setTimeout(refresh, 5000);
    }
  }

  if (!/^[a-f0-9]{64}$/.test(key)) {
    show('Open this screen from the counter’s Ready display link.');
    return;
  }
  document.addEventListener('visibilitychange', () => {
    clearTimeout(timer);
    if (ended) return;
    if (document.hidden) {
      pending?.abort();
      show('Connecting to the counter…');
    } else {
      refresh();
    }
  });
  window.addEventListener('offline', () => {
    if (!ended) {
      pending?.abort();
      show('Live updates unavailable. Please check at the counter.');
    }
  });
  window.addEventListener('online', () => {
    clearTimeout(timer);
    refresh();
  });
  refresh();
})();
