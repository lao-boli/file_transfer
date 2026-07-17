import './style.css';

type FileEntry = {
  name: string;
  path: string;
  isDirectory: boolean;
  size: number;
  modifiedAt: string;
  isImage: boolean;
};

type Settings = {
  port: number;
  restoreLastPath: boolean;
  defaultPath: string;
  lastPath: string;
  favoritePaths: string[];
};

type FileResponse = { path: string; parent: string | null; entries: FileEntry[]; skippedEntries?: number };

type TextMessage = {
  id: number;
  content: string;
  source: 'app' | 'web';
  createdAt: string;
};

const app = document.querySelector<HTMLDivElement>('#app')!;
let currentPath = '/';
let entries: FileEntry[] = [];
let favorites: string[] = [];
let selected = new Set<string>();
let search = '';
let sort = 'name';
let order = 'asc';
let layout: 'list' | 'grid' = localStorage.getItem('file-layout') === 'grid' ? 'grid' : 'list';
let skippedEntries = 0;
let searchTimer = 0;
let draggedFavorite: HTMLElement | null = null;
let favoriteOrderChanged = false;
let favoriteDragEndedAt = 0;
let messages: TextMessage[] = [];
let lastMessageId = 0;
let messageSyncRunning = false;

const icon = (name: string) => `<svg aria-hidden="true"><use href="#${name}"/></svg>`;

app.innerHTML = `
  <svg class="svg-defs" aria-hidden="true">
    <symbol id="folder" viewBox="0 0 24 24"><path d="M3.5 6.5h6l2 2h9v9a2 2 0 0 1-2 2h-13a2 2 0 0 1-2-2v-11Z"/></symbol>
    <symbol id="file" viewBox="0 0 24 24"><path d="M6 3.5h8l4 4v13H6v-17Z"/><path d="M14 3.5v4h4"/></symbol>
    <symbol id="image" viewBox="0 0 24 24"><rect x="3.5" y="4" width="17" height="16" rx="2"/><circle cx="9" cy="9" r="1.5"/><path d="m5 17 4.5-4.5 3 3 2-2 4.5 4.5"/></symbol>
    <symbol id="star" viewBox="0 0 24 24"><path d="m12 3 2.7 5.5 6.1.9-4.4 4.3 1 6.1-5.4-2.9-5.4 2.9 1-6.1-4.4-4.3 6.1-.9L12 3Z"/></symbol>
    <symbol id="upload" viewBox="0 0 24 24"><path d="M12 16V4m0 0L7.5 8.5M12 4l4.5 4.5M4 15v4.5h16V15"/></symbol>
    <symbol id="download" viewBox="0 0 24 24"><path d="M12 4v12m0 0 4.5-4.5M12 16l-4.5-4.5M4 19.5h16"/></symbol>
    <symbol id="settings" viewBox="0 0 24 24"><circle cx="12" cy="12" r="3"/><path d="M20 12a8 8 0 0 0-.1-1.2l2-1.5-2-3.4-2.5 1a8 8 0 0 0-2-1.2L15 3h-4l-.4 2.7a8 8 0 0 0-2 1.2l-2.5-1-2 3.4 2 1.5A8 8 0 0 0 6 12c0 .4 0 .8.1 1.2l-2 1.5 2 3.4 2.5-1a8 8 0 0 0 2 1.2L11 21h4l.4-2.7a8 8 0 0 0 2-1.2l2.5 1 2-3.4-2-1.5A8 8 0 0 0 20 12Z"/></symbol>
    <symbol id="message" viewBox="0 0 24 24"><path d="M5 5.5h14a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-8l-5 3v-3H5a2 2 0 0 1-2-2v-8a2 2 0 0 1 2-2Z"/><path d="M7.5 10h9M7.5 13.5h6"/></symbol>
    <symbol id="close" viewBox="0 0 24 24"><path d="m6 6 12 12M18 6 6 18"/></symbol>
  </svg>
  <div class="shell">
    <aside class="sidebar">
      <button class="brand" data-root><span class="brand-mark">${icon('folder')}</span><span><strong>文件站</strong><small>LOCAL TRANSFER</small></span></button>
      <nav><button class="nav-item active" data-view="files">${icon('folder')}<span>文件浏览器</span></button><button class="nav-item" data-view="messages">${icon('message')}<span>文本消息</span></button></nav>
      <section class="side-section">
        <div class="side-title"><span>常用目录</span><button class="icon-button" title="收藏当前目录" data-add-favorite>${icon('star')}</button></div>
        <div id="favorites"></div>
      </section>
      <footer><button class="nav-item" data-view="settings">${icon('settings')}<span>系统配置</span></button><div class="online"><i></i>局域网服务在线</div></footer>
    </aside>
    <main class="workspace">
      <section id="files-view" class="files-view">
        <header class="toolbar">
          <div id="breadcrumbs" class="breadcrumbs"></div>
          <div class="toolbar-actions">
            <label class="search"><span>⌕</span><input id="search" type="search" placeholder="搜索当前目录" /></label>
            <button class="button secondary" data-new-folder><span class="button-plus">＋</span><span>新建文件夹</span></button>
            <button class="button primary" data-upload>${icon('upload')}<span>上传文件</span></button>
            <input id="upload-input" type="file" multiple hidden />
          </div>
        </header>
        <div class="list-meta">
          <div><h1 id="directory-title">手机存储</h1><p id="entry-count">正在读取目录…</p></div>
          <div class="sort-controls"><div class="sort-select" id="sort-select"><button class="sort-trigger" id="sort-trigger" type="button"><span id="sort-label">按名称</span><span class="sort-arrow"><svg viewBox="0 0 20 20" aria-hidden="true"><path d="m6 8 4 4 4-4" /></svg></span></button><div class="sort-menu" id="sort-menu" hidden><button class="active" data-sort-value="name"><span>按名称</span><small>A–Z</small></button><button data-sort-value="modified"><span>按修改时间</span><small>日期</small></button><button data-sort-value="size"><span>按大小</span><small>容量</small></button></div></div><button class="icon-button" id="order" title="切换排序方向">↑</button><span class="control-divider"></span><div class="layout-switch"><button id="list-layout" title="列表布局">☷</button><button id="grid-layout" title="网格布局">⊞</button></div></div>
        </div>
        <div class="table-wrap" id="drop-zone">
          <table id="file-table"><thead><tr><th class="check-cell"><input id="select-all" type="checkbox" /></th><th>名称</th><th>修改时间</th><th>大小</th><th></th></tr></thead><tbody id="file-list"></tbody></table>
          <div id="file-grid" class="file-grid" hidden></div>
          <div id="empty-state" class="empty-state" hidden>${icon('folder')}<h2>这里还没有文件</h2><p>拖放文件到此处，或点击右上角上传。</p></div>
          <div id="loading" class="loading"><i></i>正在读取目录</div>
        </div>
      </section>
      <section id="messages-view" class="messages-view" hidden>
        <header class="message-header"><div><p>文本互传</p><h1>手机与网页之间<br />快速传递文本。</h1></div><span class="message-status" id="message-status"><i></i><span id="message-status-label">正在连接</span></span></header>
        <div id="message-list" class="message-list"><div class="message-empty">还没有文本消息</div></div>
        <form id="message-form" class="message-compose"><textarea id="message-input" maxlength="10000" rows="1" placeholder="输入要发送到手机的文本"></textarea><button class="button primary" id="send-message-button" type="submit">发送</button></form>
      </section>
      <section id="settings-view" class="settings-view" hidden>
        <header><p>系统配置</p><h1>选择每次连接时<br />从哪里继续。</h1></header>
        <form id="settings-form">
          <fieldset><legend>默认打开位置</legend>
            <label class="choice"><input type="radio" name="start-mode" value="last" /><span><strong>上次停留页面</strong><small>继续浏览上一次打开的目录</small></span></label>
            <label class="choice"><input type="radio" name="start-mode" value="default" /><span><strong>指定默认页面</strong><small>每次从固定目录开始</small></span></label>
          </fieldset>
          <label class="field"><span>默认目录</span><input id="default-path" placeholder="/Download" /></label>
          <p class="note">服务端口请在手机 App 中修改，重启服务后生效。</p>
          <button class="button primary save-button" type="submit">保存配置</button>
        </form>
      </section>
    </main>
    <div id="selection-bar" class="selection-bar" hidden><strong><span id="selected-count">0</span> 个项目已选择</strong><i></i><button class="button ghost" data-separate>${icon('download')}分次下载</button><button class="button primary" data-zip>${icon('download')}打包 ZIP</button><button class="icon-button" data-clear>${icon('close')}</button></div>
    <div id="folder-dialog" class="dialog" hidden><button class="dialog-backdrop" data-close-folder-dialog aria-label="关闭"></button><form id="folder-form" class="dialog-panel"><div class="dialog-icon">${icon('folder')}</div><div class="dialog-copy"><h2>新建文件夹</h2><p>文件夹将创建在当前目录 <strong id="folder-parent"></strong> 中。</p></div><label class="dialog-field"><span>文件夹名称</span><input id="folder-name" maxlength="120" autocomplete="off" placeholder="请输入名称" /></label><div class="dialog-actions"><button class="button ghost" type="button" data-close-folder-dialog>取消</button><button class="button primary" id="create-folder-button" type="submit">创建</button></div></form></div>
    <div id="preview" class="preview" hidden><button class="preview-backdrop" data-close-preview></button><div class="preview-stage"><header><span id="preview-name"></span><button class="icon-button" data-close-preview>${icon('close')}</button></header><img id="preview-image" alt="图片预览" /></div></div>
    <div id="toast" class="toast"></div>
  </div>`;

const fileList = document.querySelector<HTMLTableSectionElement>('#file-list')!;
const fileGrid = document.querySelector<HTMLDivElement>('#file-grid')!;
const loading = document.querySelector<HTMLDivElement>('#loading')!;
const emptyState = document.querySelector<HTMLDivElement>('#empty-state')!;
const uploadInput = document.querySelector<HTMLInputElement>('#upload-input')!;
const messageList = document.querySelector<HTMLDivElement>('#message-list')!;

async function api<T>(url: string, options?: RequestInit): Promise<T> {
  const response = await fetch(url, options);
  if (!response.ok) {
    const payload = await response.json().catch(() => ({ error: '请求失败' }));
    throw new Error(payload.error || '请求失败');
  }
  return response.json() as Promise<T>;
}

async function initialize() {
  try {
    const [status, settings] = await Promise.all([api<{ startPath: string }>('/api/status'), api<Settings>('/api/settings')]);
    favorites = settings.favoritePaths;
    renderFavorites();
    fillSettings(settings);
    await Promise.all([loadDirectory(status.startPath), loadMessageHistory()]);
    startMessageSync();
  } catch (error) { showToast(messageOf(error), true); }
}

async function loadDirectory(path = currentPath) {
  loading.hidden = false;
  emptyState.hidden = true;
  fileList.innerHTML = '';
  selected.clear();
  renderSelection();
  try {
    const params = new URLSearchParams({ path, search, sort, order });
    const data = await api<FileResponse>(`/api/files?${params}`);
    currentPath = data.path;
    entries = data.entries;
    skippedEntries = data.skippedEntries ?? 0;
    renderBreadcrumbs();
    renderEntries();
  } catch (error) { showToast(messageOf(error), true); }
  finally { loading.hidden = true; }
}

async function loadMessageHistory() {
  const result = await api<{ messages: TextMessage[] }>('/api/messages');
  messages = result.messages;
  lastMessageId = messages.length ? messages[messages.length - 1].id : 0;
  renderMessages();
}

async function startMessageSync() {
  if (messageSyncRunning) return;
  messageSyncRunning = true;
  const status = document.querySelector<HTMLElement>('#message-status')!;
  const label = document.querySelector('#message-status-label')!;
  while (messageSyncRunning) {
    try {
      const payload = await api<{ messages: TextMessage[] }>(`/api/messages/wait?after=${lastMessageId}`);
      status.classList.remove('reconnecting');
      label.textContent = '实时同步';
      const knownIds = new Set(messages.map((message) => message.id));
      const newMessages = payload.messages.filter((message) => !knownIds.has(message.id));
      if (newMessages.length) {
        messages.push(...newMessages);
        messages.sort((left, right) => left.id - right.id);
        if (messages.length > 200) messages = messages.slice(-200);
        lastMessageId = messages[messages.length - 1].id;
        renderMessages();
      }
    } catch (error) {
      status.classList.add('reconnecting');
      label.textContent = '正在重连';
      await new Promise((resolve) => window.setTimeout(resolve, 1500));
    }
  }
}

function renderMessages() {
  const nearBottom = messageList.scrollHeight - messageList.scrollTop - messageList.clientHeight < 100;
  if (!messages.length) {
    messageList.innerHTML = '<div class="message-empty">还没有文本消息<br><small>从手机或网页发送的内容会显示在这里。</small></div>';
    return;
  }
  messageList.innerHTML = messages.map((message) => `
    <article class="web-message ${message.source === 'web' ? 'from-web' : 'from-app'}">
      <div class="message-body">${escapeHtml(message.content)}</div>
      <footer><span>${message.source === 'web' ? '网页' : '手机'}</span><time>${formatMessageTime(message.createdAt)}</time></footer>
    </article>`).join('');
  if (nearBottom || messages.length <= 200) {
    requestAnimationFrame(() => { messageList.scrollTop = messageList.scrollHeight; });
  }
}

function renderEntries() {
  document.querySelector('#directory-title')!.textContent = currentPath === '/' ? '手机存储' : basename(currentPath);
  document.querySelector('#entry-count')!.textContent = `${entries.length} 个项目 · 当前目录内搜索${skippedEntries ? ` · ${skippedEntries} 个不可读项目已隐藏` : ''}`;
  emptyState.hidden = entries.length !== 0;
  fileList.innerHTML = entries.map((entry) => `
    <tr><td class="check-cell"><input type="checkbox" data-select="${escapeHtml(entry.path)}" ${selected.has(entry.path) ? 'checked' : ''} /></td>
    <td><button class="file-name" data-open="${escapeHtml(entry.path)}"><span class="file-icon ${entry.isDirectory ? 'folder' : entry.isImage ? 'image' : ''}">${icon(entry.isDirectory ? 'folder' : entry.isImage ? 'image' : 'file')}</span><span><strong>${escapeHtml(entry.name)}</strong><small>${entry.isDirectory ? '文件夹' : extensionLabel(entry.name)}</small></span></button></td>
    <td class="muted">${formatDate(entry.modifiedAt)}</td><td class="muted">${entry.isDirectory ? '—' : formatBytes(entry.size)}</td>
    <td class="row-actions">${entry.isImage ? `<button class="icon-button" data-preview="${escapeHtml(entry.path)}">◉</button>` : ''}${!entry.isDirectory ? `<a class="icon-button" href="/api/download?path=${encodeURIComponent(entry.path)}">${icon('download')}</a>` : ''}<span>›</span></td></tr>`).join('');
  fileGrid.innerHTML = entries.map((entry) => `
    <article class="grid-item ${selected.has(entry.path) ? 'selected' : ''}">
      <label class="grid-check"><input type="checkbox" data-select="${escapeHtml(entry.path)}" ${selected.has(entry.path) ? 'checked' : ''} /></label>
      <button class="grid-preview" data-open="${escapeHtml(entry.path)}">
        ${entry.isImage
          ? `<img loading="lazy" src="/api/preview?path=${encodeURIComponent(entry.path)}" alt="${escapeHtml(entry.name)}" />`
          : `<span class="grid-placeholder ${entry.isDirectory ? 'folder' : ''}">${icon(entry.isDirectory ? 'folder' : 'file')}<small>${entry.isDirectory ? '目录' : extensionLabel(entry.name).replace(' 文件', '')}</small></span>`}
      </button>
      <div class="grid-caption"><div><strong title="${escapeHtml(entry.name)}">${escapeHtml(entry.name)}</strong><small>${entry.isDirectory ? '文件夹' : `${formatBytes(entry.size)} · ${formatDate(entry.modifiedAt)}`}</small></div>${!entry.isDirectory ? `<a class="icon-button" href="/api/download?path=${encodeURIComponent(entry.path)}">${icon('download')}</a>` : ''}</div>
    </article>`).join('');
  renderLayout();
  const all = document.querySelector<HTMLInputElement>('#select-all')!;
  all.checked = entries.length > 0 && selected.size === entries.length;
  all.indeterminate = selected.size > 0 && selected.size < entries.length;
}

function renderLayout() {
  document.querySelector<HTMLTableElement>('#file-table')!.hidden = layout !== 'list';
  fileGrid.hidden = layout !== 'grid';
  document.querySelector('#list-layout')!.classList.toggle('active', layout === 'list');
  document.querySelector('#grid-layout')!.classList.toggle('active', layout === 'grid');
}

function renderBreadcrumbs() {
  const segments = currentPath.split('/').filter(Boolean);
  const items = ['<button data-path="/">手机存储</button>'];
  let path = '';
  for (const segment of segments) {
    path += `/${segment}`;
    items.push(`<span>›</span><button data-path="${escapeHtml(path)}">${escapeHtml(segment)}</button>`);
  }
  document.querySelector('#breadcrumbs')!.innerHTML = items.join('');
}

function renderFavorites() {
  document.querySelector('#favorites')!.innerHTML = favorites.length
    ? favorites.map((path) => `<div class="favorite" draggable="true" data-favorite-row="${escapeHtml(path)}"><span class="favorite-handle" title="拖拽排序"><i></i><i></i><i></i><i></i><i></i><i></i></span><button data-favorite="${escapeHtml(path)}">${icon('folder')}<span>${escapeHtml(basename(path) || '手机存储')}</span></button><button data-remove="${escapeHtml(path)}">×</button></div>`).join('')
    : '<p class="no-favorites">在文件浏览器中收藏常用目录</p>';
}

function renderSelection() {
  document.querySelector<HTMLDivElement>('#selection-bar')!.hidden = selected.size === 0;
  document.querySelector('#selected-count')!.textContent = String(selected.size);
}

async function uploadFiles(files: FileList | File[]) {
  if (!files.length) return;
  const form = new FormData();
  Array.from(files).forEach((file) => form.append('files', file, file.name));
  showToast(`正在上传 ${files.length} 个文件…`);
  try {
    const result = await api<{ uploaded: string[] }>(`/api/upload?path=${encodeURIComponent(currentPath)}`, { method: 'POST', body: form });
    showToast(`已上传 ${result.uploaded.length} 个文件`);
    await loadDirectory();
  } catch (error) { showToast(messageOf(error), true); }
}

async function downloadSelected(mode: 'separate' | 'zip') {
  try {
    if (mode === 'separate') {
      const result = await api<{ downloads: string[] }>('/api/download/batch', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ paths: [...selected], mode }),
      });
      result.downloads.forEach((url, index) => setTimeout(() => triggerDownload(url), index * 450));
      showToast(`已开始 ${result.downloads.length} 个下载任务`);
      return;
    }
    showToast('正在创建 ZIP 压缩包…');
    const response = await fetch('/api/download/batch', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ paths: [...selected], mode }),
    });
    if (!response.ok) throw new Error('压缩下载失败');
    const url = URL.createObjectURL(await response.blob());
    triggerDownload(url, `手机文件-${Date.now()}.zip`);
    setTimeout(() => URL.revokeObjectURL(url), 1000);
    showToast('ZIP 压缩包已开始下载');
  } catch (error) { showToast(messageOf(error), true); }
}

function triggerDownload(url: string, name?: string) {
  const anchor = document.createElement('a');
  anchor.href = url;
  if (name) anchor.download = name;
  document.body.append(anchor);
  anchor.click();
  anchor.remove();
}

async function addFavorite() {
  try {
    const result = await api<{ favoritePaths: string[] }>('/api/favorites', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ path: currentPath }),
    });
    favorites = result.favoritePaths;
    renderFavorites();
    showToast('已添加到常用目录');
  } catch (error) { showToast(messageOf(error), true); }
}

async function removeFavorite(path: string) {
  try {
    const result = await api<{ favoritePaths: string[] }>(`/api/favorites?path=${encodeURIComponent(path)}`, { method: 'DELETE' });
    favorites = result.favoritePaths;
    renderFavorites();
  } catch (error) { showToast(messageOf(error), true); }
}

async function openSettings() {
  fillSettings(await api<Settings>('/api/settings'));
}

function fillSettings(settings: Settings) {
  const mode = settings.restoreLastPath ? 'last' : 'default';
  document.querySelector<HTMLInputElement>(`input[name="start-mode"][value="${mode}"]`)!.checked = true;
  document.querySelector<HTMLInputElement>('#default-path')!.value = settings.defaultPath;
  toggleDefaultPath();
}

function toggleDefaultPath() {
  const useLast = document.querySelector<HTMLInputElement>('input[name="start-mode"]:checked')?.value === 'last';
  document.querySelector<HTMLInputElement>('#default-path')!.disabled = useLast;
}

function switchView(view: 'files' | 'messages' | 'settings') {
  document.querySelector<HTMLElement>('#files-view')!.hidden = view !== 'files';
  document.querySelector<HTMLElement>('#messages-view')!.hidden = view !== 'messages';
  document.querySelector<HTMLElement>('#settings-view')!.hidden = view !== 'settings';
  document.querySelectorAll<HTMLElement>('[data-view]').forEach((item) => item.classList.toggle('active', item.dataset.view === view));
  if (view === 'settings') openSettings().catch((error) => showToast(messageOf(error), true));
  if (view === 'messages') renderMessages();
}

document.addEventListener('click', (event) => {
  const target = event.target as HTMLElement;
  const viewButton = target.closest<HTMLElement>('[data-view]');
  if (viewButton) switchView(viewButton.dataset.view as 'files' | 'messages' | 'settings');
  const pathButton = target.closest<HTMLElement>('[data-path]');
  if (pathButton) loadDirectory(pathButton.dataset.path);
  const favorite = target.closest<HTMLElement>('[data-favorite]');
  if (favorite && Date.now() - favoriteDragEndedAt > 250) { switchView('files'); loadDirectory(favorite.dataset.favorite); }
  const remove = target.closest<HTMLElement>('[data-remove]');
  if (remove) removeFavorite(remove.dataset.remove!);
  const open = target.closest<HTMLElement>('[data-open]');
  if (open) {
    const entry = entries.find((item) => item.path === open.dataset.open);
    if (entry?.isDirectory) loadDirectory(entry.path);
    else if (entry?.isImage) showPreview(entry);
  }
  const preview = target.closest<HTMLElement>('[data-preview]');
  if (preview) {
    const entry = entries.find((item) => item.path === preview.dataset.preview);
    if (entry) showPreview(entry);
  }
  if (target.closest('[data-upload]')) uploadInput.click();
  if (target.closest('[data-new-folder]')) openFolderDialog();
  if (target.closest('[data-close-folder-dialog]')) closeFolderDialog();
  if (target.closest('[data-add-favorite]')) addFavorite();
  if (target.closest('[data-separate]')) downloadSelected('separate');
  if (target.closest('[data-zip]')) downloadSelected('zip');
  if (target.closest('[data-clear]')) { selected.clear(); renderEntries(); renderSelection(); }
  if (target.closest('[data-close-preview]')) closePreview();
  if (target.closest('[data-root]')) { switchView('files'); loadDirectory('/'); }
  if (target.closest('#sort-trigger')) {
    const menu = document.querySelector<HTMLDivElement>('#sort-menu')!;
    menu.hidden = !menu.hidden;
    document.querySelector('#sort-select')!.classList.toggle('open', !menu.hidden);
  }
  const sortOption = target.closest<HTMLButtonElement>('[data-sort-value]');
  if (sortOption) setSort(sortOption.dataset.sortValue!);
  if (!target.closest('#sort-select')) closeSortMenu();
});

const favoritesElement = document.querySelector<HTMLDivElement>('#favorites')!;
favoritesElement.addEventListener('dragstart', (event) => {
  const row = (event.target as HTMLElement).closest<HTMLElement>('[data-favorite-row]');
  if (!row) return;
  draggedFavorite = row;
  favoriteOrderChanged = false;
  row.classList.add('dragging');
  if (event.dataTransfer) {
    event.dataTransfer.effectAllowed = 'move';
    event.dataTransfer.setData('text/plain', row.dataset.favoriteRow ?? '');
  }
});

favoritesElement.addEventListener('dragover', (event) => {
  if (!draggedFavorite) return;
  const target = (event.target as HTMLElement).closest<HTMLElement>('[data-favorite-row]');
  if (!target || target === draggedFavorite) return;
  event.preventDefault();
  const bounds = target.getBoundingClientRect();
  const insertBefore = event.clientY < bounds.top + bounds.height / 2;
  favoritesElement.insertBefore(draggedFavorite, insertBefore ? target : target.nextSibling);
  favoriteOrderChanged = true;
});

favoritesElement.addEventListener('drop', (event) => event.preventDefault());
favoritesElement.addEventListener('dragend', () => {
  draggedFavorite?.classList.remove('dragging');
  draggedFavorite = null;
  favoriteDragEndedAt = Date.now();
  if (favoriteOrderChanged) persistFavoriteOrder();
  favoriteOrderChanged = false;
});

async function persistFavoriteOrder() {
  const previous = [...favorites];
  const orderedPaths = [...favoritesElement.querySelectorAll<HTMLElement>('[data-favorite-row]')]
    .map((row) => row.dataset.favoriteRow!)
    .filter(Boolean);
  favorites = orderedPaths;
  try {
    const result = await api<{ favoritePaths: string[] }>('/api/favorites', {
      method: 'PUT',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ favoritePaths: orderedPaths }),
    });
    favorites = result.favoritePaths;
    renderFavorites();
    showToast('常用目录顺序已保存');
  } catch (error) {
    favorites = previous;
    renderFavorites();
    showToast(messageOf(error), true);
  }
}

document.addEventListener('change', (event) => {
  const target = event.target as HTMLInputElement;
  if (target.matches('[data-select]')) {
    target.checked ? selected.add(target.dataset.select!) : selected.delete(target.dataset.select!);
    renderSelection();
    renderEntries();
  }
});

document.querySelector<HTMLInputElement>('#select-all')!.addEventListener('change', (event) => {
  selected = (event.target as HTMLInputElement).checked ? new Set(entries.map((entry) => entry.path)) : new Set();
  renderEntries();
  renderSelection();
});

document.querySelector<HTMLInputElement>('#search')!.addEventListener('input', (event) => {
  search = (event.target as HTMLInputElement).value;
  window.clearTimeout(searchTimer);
  searchTimer = window.setTimeout(() => loadDirectory(), 250);
});

document.querySelector('#order')!.addEventListener('click', () => {
  order = order === 'asc' ? 'desc' : 'asc';
  document.querySelector('#order')!.textContent = order === 'asc' ? '↑' : '↓';
  loadDirectory();
});

document.querySelector('#list-layout')!.addEventListener('click', () => setLayout('list'));
document.querySelector('#grid-layout')!.addEventListener('click', () => setLayout('grid'));

function setLayout(value: 'list' | 'grid') {
  layout = value;
  localStorage.setItem('file-layout', value);
  renderLayout();
}

function setSort(value: string) {
  sort = value;
  const labels: Record<string, string> = { name: '按名称', modified: '按修改时间', size: '按大小' };
  document.querySelector('#sort-label')!.textContent = labels[value];
  document.querySelectorAll<HTMLElement>('[data-sort-value]').forEach((option) => {
    option.classList.toggle('active', option.dataset.sortValue === value);
  });
  closeSortMenu();
  loadDirectory();
}

function closeSortMenu() {
  document.querySelector<HTMLDivElement>('#sort-menu')!.hidden = true;
  document.querySelector('#sort-select')!.classList.remove('open');
}

uploadInput.addEventListener('change', () => {
  if (uploadInput.files) uploadFiles(uploadInput.files);
  uploadInput.value = '';
});

const dropZone = document.querySelector<HTMLDivElement>('#drop-zone')!;
['dragenter', 'dragover'].forEach((name) => dropZone.addEventListener(name, (event) => {
  event.preventDefault();
  dropZone.classList.add('dragging');
}));
['dragleave', 'drop'].forEach((name) => dropZone.addEventListener(name, (event) => {
  event.preventDefault();
  dropZone.classList.remove('dragging');
}));
dropZone.addEventListener('drop', (event) => {
  if (event.dataTransfer?.files) uploadFiles(event.dataTransfer.files);
});

document.querySelectorAll('input[name="start-mode"]').forEach((item) => item.addEventListener('change', toggleDefaultPath));
document.querySelector<HTMLFormElement>('#settings-form')!.addEventListener('submit', async (event) => {
  event.preventDefault();
  const restoreLastPath = document.querySelector<HTMLInputElement>('input[name="start-mode"]:checked')?.value === 'last';
  const defaultPath = document.querySelector<HTMLInputElement>('#default-path')!.value.trim() || '/';
  try {
    await api<Settings>('/api/settings', {
      method: 'PUT',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ restoreLastPath, defaultPath }),
    });
    showToast('配置已保存');
  } catch (error) { showToast(messageOf(error), true); }
});

document.querySelector<HTMLFormElement>('#message-form')!.addEventListener('submit', async (event) => {
  event.preventDefault();
  const input = document.querySelector<HTMLTextAreaElement>('#message-input')!;
  const button = document.querySelector<HTMLButtonElement>('#send-message-button')!;
  const content = input.value.trim();
  if (!content) {
    input.focus();
    return;
  }
  button.disabled = true;
  button.textContent = '发送中…';
  try {
    const message = await api<TextMessage>('/api/messages', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ content }),
    });
    if (!messages.some((item) => item.id === message.id)) messages.push(message);
    lastMessageId = Math.max(lastMessageId, message.id);
    input.value = '';
    input.style.height = '';
    renderMessages();
  } catch (error) {
    showToast(messageOf(error), true);
  } finally {
    button.disabled = false;
    button.textContent = '发送';
    input.focus();
  }
});

document.querySelector<HTMLTextAreaElement>('#message-input')!.addEventListener('input', (event) => {
  const input = event.target as HTMLTextAreaElement;
  input.style.height = 'auto';
  input.style.height = `${Math.min(input.scrollHeight, 150)}px`;
});

function showPreview(entry: FileEntry) {
  document.querySelector('#preview-name')!.textContent = entry.name;
  document.querySelector<HTMLImageElement>('#preview-image')!.src = `/api/preview?path=${encodeURIComponent(entry.path)}`;
  document.querySelector<HTMLDivElement>('#preview')!.hidden = false;
}

function closePreview() {
  document.querySelector<HTMLDivElement>('#preview')!.hidden = true;
  document.querySelector<HTMLImageElement>('#preview-image')!.src = '';
}

function openFolderDialog() {
  document.querySelector('#folder-parent')!.textContent = currentPath;
  document.querySelector<HTMLDivElement>('#folder-dialog')!.hidden = false;
  const input = document.querySelector<HTMLInputElement>('#folder-name')!;
  input.value = '';
  window.setTimeout(() => input.focus(), 30);
}

function closeFolderDialog() {
  document.querySelector<HTMLDivElement>('#folder-dialog')!.hidden = true;
}

document.querySelector<HTMLFormElement>('#folder-form')!.addEventListener('submit', async (event) => {
  event.preventDefault();
  const input = document.querySelector<HTMLInputElement>('#folder-name')!;
  const button = document.querySelector<HTMLButtonElement>('#create-folder-button')!;
  const name = input.value.trim();
  if (!name) {
    input.focus();
    showToast('请输入文件夹名称', true);
    return;
  }
  button.disabled = true;
  button.textContent = '创建中…';
  try {
    await api<{ path: string }>('/api/directories', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ path: currentPath, name }),
    });
    closeFolderDialog();
    showToast(`文件夹“${name}”已创建`);
    await loadDirectory();
  } catch (error) {
    showToast(messageOf(error), true);
    input.focus();
    input.select();
  } finally {
    button.disabled = false;
    button.textContent = '创建';
  }
});

function showToast(message: string, error = false) {
  const toast = document.querySelector<HTMLDivElement>('#toast')!;
  toast.textContent = message;
  toast.classList.toggle('error', error);
  toast.classList.add('visible');
  window.setTimeout(() => toast.classList.remove('visible'), 2600);
}

function messageOf(error: unknown) { return error instanceof Error ? error.message : '操作失败'; }
function basename(path: string) { return path.split('/').filter(Boolean).pop() ?? ''; }
function extensionLabel(name: string) { const ext = name.split('.').pop(); return ext && ext !== name ? `${ext.toUpperCase()} 文件` : '文件'; }
function formatBytes(bytes: number) { if (!bytes) return '0 B'; const units = ['B', 'KB', 'MB', 'GB', 'TB']; const index = Math.min(Math.floor(Math.log(bytes) / Math.log(1024)), units.length - 1); return `${(bytes / 1024 ** index).toFixed(index ? 1 : 0)} ${units[index]}`; }
function formatDate(value: string) { return new Intl.DateTimeFormat('zh-CN', { month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit' }).format(new Date(value)); }
function formatMessageTime(value: string) { return new Intl.DateTimeFormat('zh-CN', { month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit' }).format(new Date(value)); }
function escapeHtml(value: string) { return value.replace(/[&<>'"]/g, (character) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', "'": '&#39;', '"': '&quot;' }[character]!)); }

initialize();
