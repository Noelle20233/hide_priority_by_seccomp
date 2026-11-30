(() => {
  'use strict';
  const { lang, t } = window.CQUidI18n;
  const SCRIPT = '/data/adb/modules/cq_uid_seccomp/control.sh';
  const builtins = new Set([
    'com.chunqiunativecheck',
    'com.chunqiu.appvisibilitydemo'
  ]);
  const $ = id => document.getElementById(id);
  let saved = null, packages = [], mode = 'manual', busy = false, serial = 0, detailFor = '';
  let modeMessage = '';
  let listenerEnabled = false;
  const validPackage = value => value.length <= 255 && /^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)+$/.test(value);
  const signature = (enabled, list) => JSON.stringify([enabled, [...list].sort()]);
  const dirty = () => {
    if (!saved) return false;
    if (mode === 'manual') return signature($('enabled').checked, packages) !== signature(saved.enabled, saved.packages);
    return $('enabled').checked !== saved.enabled;
  };
  const stateError = state => state?.error || (state?.sync && state.sync.ok === false ? state.sync.error : '');
  const friendlyError = message => {
    if (!message) return '';
    if (/config\.json was not found/i.test(message)) return t('hmaMissing');
    if (/cannot read the installed package list/i.test(message)) return t('pmFailed');
    if (/another sync is already running/i.test(message)) return t('syncBusy');
    if (/timed out|timeout/i.test(message)) return t('syncTimeout');
    return message;
  };
  function feedback(message, error = false) { $('feedback').textContent = message; $('feedback').classList.toggle('error', error); }
  function command(args, timeout = 30000) {
    return new Promise((resolve, reject) => {
      if (!window.ksu || typeof window.ksu.exec !== 'function') return reject(new Error(t('missingBridge')));
      const name = 'cqUidCallback' + (++serial);
      const timer = setTimeout(() => { delete window[name]; reject(new Error(t('timeout'))); }, timeout);
      window[name] = (code, stdout, stderr) => {
        clearTimeout(timer); delete window[name];
        if (code !== 0) return reject(new Error((stderr || stdout || t('operationFailed')).trim()));
        try { resolve(JSON.parse(stdout)); } catch { reject(new Error(t('invalidResponse'))); }
      };
      try { window.ksu.exec('CQ_LANG=' + lang + ' sh ' + SCRIPT + ' ' + args, '{}', name); }
      catch (error) { clearTimeout(timer); delete window[name]; reject(error); }
    });
  }
  function formatTime(seconds) {
    try { return new Date(seconds * 1000).toLocaleString(lang === 'zh' ? 'zh-CN' : lang); }
    catch { return String(seconds); }
  }
  function closeDetail() {
    detailFor = '';
    $('detail').hidden = true;
    $('detail').replaceChildren();
  }
  function renderSync(sync) {
    const meta = $('sync-meta'), warnings = $('sync-warnings'), list = $('callers');
    list.replaceChildren();
    warnings.hidden = true; warnings.textContent = '';
    $('empty-callers').hidden = false;
    if (!sync) {
      meta.textContent = t('notSynced');
      $('empty-callers').hidden = false;
      return;
    }
    if (sync.ok === false) {
      meta.textContent = (sync.error || t('syncFailed'));
      $('empty-callers').hidden = true;
      return;
    }
    const parts = [t('rulesCount', { rules: sync.rules }), t('callersCount', { count: (sync.callers || []).length })];
    if (sync.generated) parts.push(t('lastSync', { time: formatTime(sync.generated) }));
    if (sync.source) parts.push(t('sourcePath', { path: sync.source }));
    meta.textContent = parts.join('\n');
    const notes = [];
    if (sync.preset_cache_found) notes.push(t('presetCacheOk'));
    else notes.push(t('presetCacheMissing'));
    if (sync.system_source === 'packages.list' || sync.system_source === 'data-user') notes.push(t('systemApprox'));
    if (Array.isArray(sync.missing_presets) && sync.missing_presets.length) notes.push(t('missingPresets', { names: sync.missing_presets.join(', ') }));
    if (sync.skipped_targets) notes.push(t('skippedTargets', { count: sync.skipped_targets }));
    if (Array.isArray(sync.skipped_callers) && sync.skipped_callers.length) {
      notes.push(t('skippedCallers', { names: sync.skipped_callers.map(item => item.package).join(', ') }));
    }
    if (notes.length) { warnings.hidden = false; warnings.textContent = notes.join('\n'); }
    const callers = Array.isArray(sync.callers) ? sync.callers : [];
    $('empty-callers').hidden = callers.length !== 0;
    const fragment = document.createDocumentFragment();
    callers.forEach(caller => {
      const item = document.createElement('li'); item.className = 'package-row';
      const body = document.createElement('div'); body.className = 'package-body';
      const name = document.createElement('div'); name.className = 'package-name'; name.textContent = caller.package;
      const count = document.createElement('div'); count.className = 'caller-count'; count.textContent = t('targetsCount', { count: caller.targets });
      body.append(name, count);
      const open = document.createElement('button'); open.className = 'details-button'; open.type = 'button';
      open.setAttribute('aria-label', t('detailTitle') + ': ' + caller.package);
      open.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M9 6l6 6-6 6"/></svg>';
      open.addEventListener('click', () => loadDetails(caller.package));
      item.append(body, open); fragment.append(item);
    });
    list.append(fragment);
  }
  async function loadDetails(packageName, silent = false) {
    if (!validPackage(packageName)) return;
    detailFor = packageName;
    const detail = $('detail');
    if (!silent) detail.textContent = t('processing');
    detail.hidden = false;
    try {
      const result = await command('details ' + packageName, 20000);
      if (result.ok === false) throw new Error(result.error || t('operationFailed'));
      detail.replaceChildren();
      const heading = document.createElement('div'); heading.className = 'detail-heading';
      const title = document.createElement('strong'); title.textContent = t('detailTitle') + ' · ' + packageName;
      const close = document.createElement('button'); close.className = 'remove'; close.type = 'button';
      close.setAttribute('aria-label', t('closeDetail'));
      close.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M6 18L18 6"/></svg>';
      close.addEventListener('click', closeDetail);
      heading.append(title, close);
      const items = document.createElement('ul'); items.className = 'detail-list';
      const targets = Array.isArray(result.targets) ? result.targets : [];
      if (!targets.length) {
        const empty = document.createElement('li'); empty.textContent = t('detailEmpty'); items.append(empty);
      }
      targets.forEach(target => {
        const item = document.createElement('li');
        item.textContent = target.package + ' · ' + target.app_id;
        items.append(item);
      });
      detail.append(heading, items);
    } catch (error) {
      detail.textContent = error.message;
    }
  }
  function renderPackages() {
    $('count').textContent = packages.length;
    $('packages').replaceChildren();
    packages.forEach(name => {
      const item = document.createElement('li'); item.className = 'package-row';
      const body = document.createElement('div'); body.className = 'package-body';
      const packageName = document.createElement('div'); packageName.className = 'package-name'; packageName.textContent = name;
      body.append(packageName);
      if (builtins.has(name)) { const badge = document.createElement('span'); badge.className = 'badge'; badge.textContent = t('builtin'); body.append(badge); }
      const remove = document.createElement('button'); remove.className = 'remove'; remove.type = 'button'; remove.disabled = busy;
      remove.setAttribute('aria-label', t('remove', { package: name }));
      remove.dataset.package = name;
      remove.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M6 18L18 6"/></svg>';
      remove.addEventListener('click', () => { packages = packages.filter(p => p !== name); render(); feedback(t('removed')); });
      item.append(body, remove); $('packages').append(item);
    });
    $('empty').hidden = packages.length !== 0;
  }
  function render() {
    const ready = saved !== null && !busy;
    $('mode-manual').classList.toggle('active', mode === 'manual');
    $('mode-hma').classList.toggle('active', mode === 'hma-oss');
    $('mode-manual').setAttribute('aria-pressed', String(mode === 'manual'));
    $('mode-hma').setAttribute('aria-pressed', String(mode === 'hma-oss'));
    $('manual-panel').hidden = mode !== 'manual';
    $('sync-panel').hidden = mode !== 'hma-oss';
    $('mode-error').textContent = modeMessage || saved?.error || '';
    renderPackages();
    if (mode === 'hma-oss') renderSync(saved?.sync || null);
    else closeDetail();
    for (const id of ['package-name', 'add', 'defaults']) $(id).disabled = !ready || mode !== 'manual';
    $('enabled').disabled = !ready;
    $('refresh').disabled = busy;
    $('sync').disabled = !ready || mode !== 'hma-oss';
    $('diag').disabled = !ready;
    $('stealth').disabled = !ready;
    $('mode-manual').disabled = !ready;
    $('mode-hma').disabled = !ready;
    $('save').disabled = !ready || (!dirty() && !saved.moduleDisabled);
    $('save').textContent = t(mode === 'hma-oss' ? 'applySwitch' : busy ? 'processing' : 'save');
    $('save-hint').textContent = t(busy ? 'wait' : !saved ? 'disconnected' : dirty() ? 'unsaved' : 'saved');
    if (!saved) {
      $('status-text').textContent = t('disconnected');
    } else if (!$('enabled').checked) {
      $('status-text').textContent = t(dirty() ? 'disablePending' : 'disabled');
    } else if (mode === 'hma-oss') {
      const sync = saved.sync;
      const active = sync && sync.ok ? t('activeRules', { rules: sync.rules }) : t('syncNeeded');
      $('status-text').textContent = active + (dirty() ? t('pendingSave') : '');
    } else {
      $('status-text').textContent = t(packages.length === 1 ? 'selectedOne' : 'selected', { count: packages.length }) + (dirty() ? t('pendingSave') : '');
    }
    if (saved) {
      $('notice').hidden = !saved.pendingUpdate && !saved.moduleDisabled;
      $('notice').textContent = saved.pendingUpdate ? t('updateNotice') : saved.moduleDisabled ? t('disabledNotice') : '';
    }
  }
  function accept(state) {
    if (!state || typeof state !== 'object') throw new Error(t('invalidResponse'));
    if (!Array.isArray(state.packages) || !state.packages.every(validPackage) || typeof state.enabled !== 'boolean') throw new Error(t('invalidConfig'));
    mode = state.mode === 'hma-oss' ? 'hma-oss' : 'manual';
    saved = state;
    packages = [...new Set(state.packages)];
    $('enabled').checked = state.enabled;
    listenerEnabled = state.listener === true;
    $('stealth').checked = !listenerEnabled;
    $('version').textContent = state.version || '—';
    closeDetail();
    render();
  }
  function scrollModeError() {
    try { $('mode-error').scrollIntoView({ block: 'center' }); } catch { /* older WebView */ }
  }
  async function load() {
    if (busy) return;
    if (dirty()) { modeMessage = t('saveBeforeRefresh'); render(); scrollModeError(); feedback(modeMessage, true); return; }
    busy = true; modeMessage = ''; render();
    try { accept(await command('status')); feedback(''); }
    catch (error) { modeMessage = friendlyError(error.message); feedback(modeMessage, true); }
    finally { busy = false; render(); if (modeMessage) scrollModeError(); }
  }
  async function switchSource(target) {
    if (busy || !saved || mode === target) return;
    if (dirty()) { modeMessage = t('saveBeforeRefresh'); render(); scrollModeError(); feedback(modeMessage, true); return; }
    busy = true; modeMessage = t('switching'); render(); feedback(t('switching'));
    try {
      const state = await command('source ' + target, 120000);
      accept(state);
      const error = friendlyError(stateError(state));
      modeMessage = error;
      feedback(error || (target === 'hma-oss' ? t('syncedFeedback') : t('modeSwitched')), Boolean(error));
    } catch (error) { modeMessage = friendlyError(error.message); feedback(modeMessage, true); }
    finally { busy = false; render(); if (modeMessage) scrollModeError(); }
  }
  async function syncNow() {
    if (busy || !saved) return;
    busy = true; modeMessage = t('syncing'); render(); feedback(t('syncing'));
    try {
      const state = await command('sync', 120000);
      accept(state);
      const error = friendlyError(stateError(state));
      const sync = state.sync;
      modeMessage = error || (sync && sync.ok === false ? t('syncFailed') : '');
      feedback(error || (sync && sync.ok ? t('syncDone', { rules: sync.rules, count: (sync.callers || []).length }) : t('syncFailed')), Boolean(error));
    } catch (error) { modeMessage = friendlyError(error.message); feedback(modeMessage, true); }
    finally { busy = false; render(); if (modeMessage) scrollModeError(); }
  }
  async function diagnose() {
    if (busy || !saved) return;
    busy = true; modeMessage = t('diagnosing'); render();
    const output = $('diag-output');
    try {
      const result = await command('diag', 60000);
      if (!result || result.ok === false) throw new Error(result?.error || t('operationFailed'));
      output.textContent = result.text || JSON.stringify(result, null, 2);
      output.hidden = false;
      modeMessage = '';
    } catch (error) { modeMessage = error.message; }
    finally { busy = false; render(); if (modeMessage) scrollModeError(); }
  }
  $('add-form').addEventListener('submit', event => {
    event.preventDefault();
    if (mode !== 'manual') return;
    const name = $('package-name').value.trim();
    let error = !validPackage(name) ? t('invalidPackage') : packages.includes(name) ? t('duplicate') : packages.length >= 128 ? t('limit') : '';
    $('input-error').textContent = error; $('package-name').setAttribute('aria-invalid', error ? 'true' : 'false');
    if (error) return;
    packages.push(name); $('package-name').value = ''; render(); feedback(t('added')); $('package-name').focus();
  });
  $('enabled').addEventListener('change', () => { render(); feedback(t('toggleChanged')); });
  $('defaults').addEventListener('click', () => { packages = [...new Set([...packages, ...builtins])]; render(); feedback(t('defaultsAdded')); });
  $('refresh').addEventListener('click', load);
  $('mode-manual').addEventListener('click', () => switchSource('manual'));
  $('mode-hma').addEventListener('click', () => switchSource('hma-oss'));
  $('sync').addEventListener('click', syncNow);
  $('diag').addEventListener('click', diagnose);
  $('stealth').addEventListener('change', async () => {
    if (busy || !saved) { $('stealth').checked = !listenerEnabled; return; }
    if (dirty()) {
      $('stealth').checked = !listenerEnabled;
      modeMessage = t('saveBeforeRefresh');
      render(); scrollModeError(); feedback(modeMessage, true);
      return;
    }
    const stealthWanted = $('stealth').checked;
    const wanted = stealthWanted ? 0 : 1;
    busy = true;
    modeMessage = stealthWanted ? t('stealthApplyingOn') : t('stealthApplyingOff');
    render(); feedback(modeMessage);
    try {
      const state = await command('listener ' + wanted, 120000);
      accept(state);
      const error = friendlyError(stateError(state));
      modeMessage = error;
      feedback(error || t(stealthWanted ? 'stealthOn' : 'stealthOff'), Boolean(error));
    } catch (error) {
      modeMessage = friendlyError(error.message);
      $('stealth').checked = !listenerEnabled;
      feedback(modeMessage, true);
    } finally { busy = false; render(); if (modeMessage) scrollModeError(); }
  });
  $('save').addEventListener('click', async () => {
    if (busy || !saved) return;
    busy = true; modeMessage = t('saving'); render(); feedback(t('saving'));
    try {
      let state;
      if (mode === 'manual') {
        if ($('enabled').checked && packages.length === 0) { busy = false; modeMessage = t('emptyScope'); render(); scrollModeError(); feedback(modeMessage, true); return; }
        const payload = `enabled=${$('enabled').checked ? 1 : 0}\n${packages.join('\n')}${packages.length ? '\n' : ''}`;
        // Payload is validated ASCII; only Base64 crosses the shell argument boundary.
        state = await command('save ' + btoa(payload) + ' apply', 60000);
      } else {
        state = await command('enable ' + ($('enabled').checked ? 1 : 0), 60000);
      }
      accept(state);
      const error = friendlyError(stateError(state));
      modeMessage = error;
      feedback(error || t(state.pendingUpdate ? 'savedReboot' : 'applied'), Boolean(error));
    } catch (error) { modeMessage = friendlyError(error.message); feedback(modeMessage, true); }
    finally { busy = false; render(); if (modeMessage) scrollModeError(); }
  });
  load();
})();