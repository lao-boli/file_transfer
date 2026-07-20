import './style.css';
import { applyThemePalette } from './theme';

applyThemePalette('#006BE6');

declare global {
  interface Window {
    FileTransferMobile?: { postMessage(message: string): void };
  }
}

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
  localHostName: string;
  restoreLastPath: boolean;
  defaultPath: string;
  lastPath: string;
  uploadConflictPolicy: UploadConflictPolicy;
  favoritePaths: string[];
};

type UploadConflictPolicy = 'ask' | 'overwrite' | 'rename' | 'skip';
type UploadDecision = Exclude<UploadConflictPolicy, 'ask'>;
type AppView = 'files' | 'gallery' | 'messages' | 'settings';
type MobileSelectionMode = 'normal' | 'free' | 'range';
type AppRoute = {
  view: AppView;
  path?: string;
  albumId?: string;
  albumName?: string;
};

type FileClipboard = {
  entry: FileEntry;
  operation: 'copy' | 'move';
};

type PreviewItem = {
  name: string;
  url: string;
  key: string;
};

function configureMobileAppViewport() {
  if (!usingMobileReceiver()) return;
  const viewport = document.querySelector<HTMLMetaElement>('meta[name="viewport"]');
  if (!viewport) return;
  const deviceWidth = Math.max(320, window.innerWidth);
  const layoutWidth = deviceWidth < 560 ? 480 : deviceWidth;
  const initialScale = Math.min(1, deviceWidth / layoutWidth);
  viewport.content = [
    `width=${Math.round(layoutWidth)}`,
    `initial-scale=${initialScale.toFixed(4)}`,
    `minimum-scale=${initialScale.toFixed(4)}`,
    `maximum-scale=${initialScale.toFixed(4)}`,
    'user-scalable=no',
    'viewport-fit=cover',
  ].join(', ');
}

type UploadConflict = {
  index: number;
  name: string;
  isDirectory: boolean;
  isDuplicate: boolean;
};

type TransferTask = {
  id: number;
  label: string;
  detail: string;
  loaded: number;
  total: number;
  status: 'running' | 'done' | 'error';
};

type ConflictSession = {
  conflicts: UploadConflict[];
  cursor: number;
  decisions: Map<number, UploadDecision>;
  resolve: (value: Map<number, UploadDecision> | null) => void;
};

type FileResponse = { path: string; parent: string | null; entries: FileEntry[]; skippedEntries?: number };

type TextMessage = {
  id: number;
  content: string;
  source: 'app' | 'web';
  createdAt: string;
};

type GalleryAlbum = {
  id: string;
  name: string;
  coverId: number;
  count: number;
  modifiedAt: number;
};

type GalleryPhoto = {
  id: number;
  name: string;
  mimeType: string;
  size: number;
  width: number;
  height: number;
  modifiedAt: number;
};

const app = document.querySelector<HTMLDivElement>('#app')!;
configureMobileAppViewport();
let currentPath = '/';
let entries: FileEntry[] = [];
let favorites: string[] = [];
let selected = new Set<string>();
let selectionAnchorPath: string | null = null;
let mobileSelectionMode: MobileSelectionMode = 'normal';
let mobileRangeStartPath: string | null = null;
let search = '';
const savedSort = localStorage.getItem('file-sort');
let sort = savedSort === 'modified' || savedSort === 'size' ? savedSort : 'name';
let order = localStorage.getItem('file-order') === 'desc' ? 'desc' : 'asc';
let layout: 'list' | 'grid' = localStorage.getItem('file-layout') === 'grid' ? 'grid' : 'list';
let skippedEntries = 0;
let searchTimer = 0;
let draggedFavorite: HTMLElement | null = null;
let favoriteOrderChanged = false;
let favoriteDragEndedAt = 0;
let messages: TextMessage[] = [];
let lastMessageId = 0;
let messageSyncRunning = false;
let galleryAlbums: GalleryAlbum[] = [];
let galleryPhotos: GalleryPhoto[] = [];
let galleryLoaded = false;
let gallerySelected = new Set<number>();
let galleryShowingAll = false;
let currentView: AppView = 'files';
let uploadConflictPolicy: UploadConflictPolicy = 'ask';
let transferSequence = 0;
let transferTasks: TransferTask[] = [];
let historyIndex = 0;
let maxHistoryIndex = 0;
let routeApplying = false;
let conflictSession: ConflictSession | null = null;
let currentRoute: AppRoute = { view: 'files', path: '/' };
let contextEntry: FileEntry | null = null;
let clipboard: FileClipboard | null = null;
let renameEntry: FileEntry | null = null;
let deleteEntry: FileEntry | null = null;
let previewItems: PreviewItem[] = [];
let previewIndex = -1;
let previewZoom = 1;
let previewPanX = 0;
let previewPanY = 0;
let previewDragPointerId: number | null = null;
let previewDragStartX = 0;
let previewDragStartY = 0;
let previewDragOriginX = 0;
let previewDragOriginY = 0;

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
    <symbol id="arrow-left" viewBox="0 0 24 24"><path d="m14.5 6-6 6 6 6"/></symbol>
    <symbol id="arrow-right" viewBox="0 0 24 24"><path d="m9.5 6 6 6-6 6"/></symbol>
    <symbol id="open" viewBox="0 0 24 24"><path d="M5 19 19 5M10 5h9v9"/><path d="M19 16v3H5V5h3"/></symbol>
    <symbol id="rename" viewBox="0 0 24 24"><path d="M4 19.5h5l10-10-5-5-10 10v5Z"/><path d="m12.5 6 5 5M4 10V4h6"/></symbol>
    <symbol id="copy" viewBox="0 0 24 24"><rect x="8" y="8" width="11" height="11" rx="2"/><path d="M16 8V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h2"/></symbol>
    <symbol id="cut" viewBox="0 0 24 24"><circle cx="6.5" cy="6.5" r="2.5"/><circle cx="6.5" cy="17.5" r="2.5"/><path d="m9 8 10 10M9 16 19 6"/></symbol>
    <symbol id="trash" viewBox="0 0 24 24"><path d="M5 7h14M9 7V4h6v3M7 7l1 13h8l1-13M10 11v5M14 11v5"/></symbol>
    <symbol id="paste" viewBox="0 0 24 24"><path d="M9 5h6M9 3.5h6v3H9z"/><path d="M7 5H5v16h14V5h-2M9 12h6M12 9l3 3-3 3"/></symbol>
    <symbol id="menu" viewBox="0 0 24 24"><path d="M4 7h16M4 12h16M4 17h16"/></symbol>
    <symbol id="select-free" viewBox="0 0 24 24"><rect x="4" y="4" width="6" height="6" rx="1"/><rect x="14" y="4" width="6" height="6" rx="1"/><rect x="4" y="14" width="6" height="6" rx="1"/><path d="m14.5 17 2 2 4-5"/></symbol>
    <symbol id="select-range" viewBox="0 0 24 24"><path d="M5 8V5h14v3M5 16v3h14v-3"/><circle cx="7" cy="12" r="1.5"/><circle cx="17" cy="12" r="1.5"/><path d="M9.5 12h5"/></symbol>
    <symbol id="fullscreen-exit" viewBox="0 0 24 24"><path d="M9 4v5H4M15 4v5h5M9 20v-5H4M15 20v-5h5"/></symbol>
  </svg>
  <div class="shell">
    <aside class="sidebar">
      <button class="mobile-drawer-close icon-button" data-close-mobile-drawer aria-label="关闭菜单">${icon('close')}</button>
      <button class="brand" data-root><span class="brand-mark">${icon('folder')}</span><span><strong>文件站</strong><small>LOCAL TRANSFER</small></span></button>
      <nav><button class="nav-item active" data-view="files">${icon('folder')}<span>文件浏览器</span></button><button class="nav-item" data-view="gallery">${icon('image')}<span>手机相册</span></button><button class="nav-item" data-view="messages">${icon('message')}<span>文本消息</span></button><button class="nav-item mobile-app-fullscreen-only" data-exit-app-fullscreen>${icon('fullscreen-exit')}<span>退出全屏</span></button></nav>
      <section class="side-section">
        <div class="side-title"><span>常用目录</span><button class="icon-button" title="收藏当前目录" data-add-favorite>${icon('star')}</button></div>
        <div id="favorites"></div>
      </section>
      <footer><button class="nav-item" data-view="settings">${icon('settings')}<span>系统配置</span></button><div class="online"><i></i>局域网服务在线</div></footer>
    </aside>
    <button class="mobile-drawer-backdrop" data-close-mobile-drawer aria-label="关闭菜单" hidden></button>
    <main class="workspace">
      <div class="route-bar"><button class="mobile-menu-button icon-button" data-mobile-menu aria-label="打开菜单" aria-expanded="false">${icon('menu')}</button><div class="route-buttons"><button class="icon-button" id="route-back" title="返回上一页">${icon('arrow-left')}</button><button class="icon-button" id="route-forward" title="前进到下一页">${icon('arrow-right')}</button></div><span id="route-location">文件浏览器</span></div>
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
      <section id="gallery-view" class="gallery-view" hidden>
        <header class="gallery-header"><div><button class="gallery-back" id="gallery-back" hidden>← 返回相册</button><p>手机相册</p><h1 id="gallery-title">全部相册</h1><span id="gallery-subtitle">通过 Android MediaStore 读取</span></div><div class="gallery-actions"><button class="button secondary" id="gallery-select-all" hidden>全选照片</button><button class="button secondary" id="refresh-gallery">刷新相册</button></div></header>
        <div id="album-grid" class="album-grid"></div>
        <div id="gallery-photo-grid" class="gallery-photo-grid" hidden></div>
        <div id="gallery-loading" class="gallery-loading" hidden><i></i>正在读取手机相册</div>
        <div id="gallery-empty" class="gallery-empty" hidden>${icon('image')}<h2>没有可显示的图片</h2><p>请确认 App 已获得照片访问权限。</p></div>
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
          <label class="field"><span>局域网访问名称</span><div class="suffix-input"><input id="local-host-name" maxlength="63" placeholder="fs" /><strong>.local</strong></div><small>保存后需在手机 App 中重启服务，例如 fs.local</small></label>
          <fieldset class="conflict-settings"><legend>上传文件重名时</legend>
            <label class="choice"><input type="radio" name="upload-conflict-policy" value="ask" /><span><strong>每次询问</strong><small>逐个选择覆盖、自动重命名或跳过</small></span></label>
            <label class="choice"><input type="radio" name="upload-conflict-policy" value="overwrite" /><span><strong>默认全部覆盖</strong><small>用新文件替换手机上的同名文件</small></span></label>
            <label class="choice"><input type="radio" name="upload-conflict-policy" value="rename" /><span><strong>默认全部自动重命名</strong><small>保留原文件并生成“文件 (1)”名称</small></span></label>
            <label class="choice"><input type="radio" name="upload-conflict-policy" value="skip" /><span><strong>默认全部跳过</strong><small>仅上传不存在同名项的文件</small></span></label>
          </fieldset>
          <p class="note">服务端口请在手机 App 中修改，重启服务后生效。</p>
          <button class="button primary save-button" type="submit">保存配置</button>
        </form>
      </section>
    </main>
    <nav class="mobile-bottom-bar" aria-label="移动端操作栏">
      <div class="mobile-selection-control">
        <div class="mobile-selection-popup" id="mobile-selection-popup" role="menu" aria-label="选择多选模式" hidden>
          <button data-mobile-selection="free" role="menuitem" aria-pressed="false">${icon('select-free')}<span><strong>自由多选</strong><small>逐个添加或取消项目</small></span><i></i></button>
          <button data-mobile-selection="range" role="menuitem" aria-pressed="false">${icon('select-range')}<span><strong>区间多选</strong><small>依次选择起点和终点</small></span><i></i></button>
        </div>
        <button class="mobile-bottom-action" data-mobile-selection-trigger aria-label="选择多选模式" aria-expanded="false">${icon('select-free')}<span>多选</span></button>
      </div>
      <button class="mobile-bottom-action" data-mobile-menu aria-label="打开菜单" aria-expanded="false">${icon('menu')}<span>菜单</span></button>
    </nav>
    <div id="selection-bar" class="selection-bar" hidden><strong><span id="selected-count">0</span> 个项目已选择</strong><i></i><button class="button ghost" data-separate>${icon('download')}分次下载</button><button class="button primary" data-zip>${icon('download')}打包 ZIP</button><button class="icon-button" data-clear>${icon('close')}</button></div>
    <div id="gallery-selection-bar" class="selection-bar gallery-selection-bar" hidden><strong><span id="gallery-selected-count">0</span> 张照片已选择</strong><i></i><button class="button ghost" data-gallery-separate>${icon('download')}分次下载</button><button class="button primary" data-gallery-zip>${icon('download')}打包 ZIP</button><button class="icon-button" data-gallery-clear>${icon('close')}</button></div>
    <div id="clipboard-bar" class="clipboard-bar" hidden><span class="clipboard-icon">${icon('copy')}</span><div><strong id="clipboard-title"></strong><small id="clipboard-detail"></small></div><button class="button primary" data-paste-clipboard>${icon('paste')}粘贴到当前目录</button><button class="icon-button" data-clear-clipboard title="取消">${icon('close')}</button></div>
    <div id="folder-dialog" class="dialog" hidden><button class="dialog-backdrop" data-close-folder-dialog aria-label="关闭"></button><form id="folder-form" class="dialog-panel"><div class="dialog-icon">${icon('folder')}</div><div class="dialog-copy"><h2>新建文件夹</h2><p>文件夹将创建在当前目录 <strong id="folder-parent"></strong> 中。</p></div><label class="dialog-field"><span>文件夹名称</span><input id="folder-name" maxlength="120" autocomplete="off" placeholder="请输入名称" /></label><div class="dialog-actions"><button class="button ghost" type="button" data-close-folder-dialog>取消</button><button class="button primary" id="create-folder-button" type="submit">创建</button></div></form></div>
    <div id="rename-dialog" class="dialog" hidden><button class="dialog-backdrop" data-close-rename-dialog aria-label="关闭"></button><form id="rename-form" class="dialog-panel compact-dialog"><div class="dialog-icon">${icon('rename')}</div><div class="dialog-copy"><h2>重命名</h2><p>为 <strong id="rename-current-name"></strong> 输入新名称。</p></div><label class="dialog-field"><span>新名称</span><input id="rename-name" maxlength="255" autocomplete="off" /></label><div class="dialog-actions"><button class="button ghost" type="button" data-close-rename-dialog>取消</button><button class="button primary" id="rename-button" type="submit">保存</button></div></form></div>
    <div id="delete-dialog" class="dialog" hidden><button class="dialog-backdrop" data-close-delete-dialog aria-label="关闭"></button><div class="dialog-panel compact-dialog danger-dialog"><div class="dialog-icon">${icon('trash')}</div><div class="dialog-copy"><h2>删除这个项目？</h2><p><strong id="delete-name"></strong><span id="delete-description"></span></p></div><div class="dialog-actions"><button class="button ghost" type="button" data-close-delete-dialog>取消</button><button class="button danger" id="delete-button" type="button" data-confirm-delete>删除</button></div></div></div>
    <div id="conflict-dialog" class="dialog" hidden><button class="dialog-backdrop" data-conflict-cancel aria-label="取消上传"></button><div class="dialog-panel conflict-panel"><div class="dialog-icon conflict-icon">!</div><div class="dialog-copy"><h2>发现同名文件</h2><p><strong id="conflict-name"></strong> 已存在于当前目录。请选择本次处理方式。</p></div><div class="conflict-progress"><span id="conflict-position"></span><i><b id="conflict-progress-bar"></b></i></div><div class="conflict-actions"><button class="conflict-option" data-conflict-choice="overwrite"><strong>覆盖</strong><small>替换这个文件</small></button><button class="conflict-option" data-conflict-choice="rename"><strong>自动重命名</strong><small>保留两个文件</small></button><button class="conflict-option" data-conflict-choice="skip"><strong>跳过</strong><small>不上传这个文件</small></button></div><div class="conflict-all"><span>应用到剩余冲突</span><button data-conflict-all="overwrite">全部覆盖</button><button data-conflict-all="rename">全部自动重命名</button><button data-conflict-all="skip">全部跳过</button></div><div class="dialog-actions"><button class="button ghost" type="button" data-conflict-cancel>取消上传</button></div></div></div>
    <div id="preview" class="preview" hidden><button class="preview-backdrop" data-close-preview></button><button class="preview-nav previous" data-preview-previous aria-label="上一张">${icon('arrow-left')}</button><div class="preview-stage"><header><div><span id="preview-name"></span><small id="preview-position"></small></div><button class="icon-button" data-close-preview>${icon('close')}</button></header><img id="preview-image" alt="图片预览" draggable="false" /></div><button class="preview-nav next" data-preview-next aria-label="下一张">${icon('arrow-right')}</button></div>
    <aside id="transfer-panel" class="transfer-panel" hidden><header><div><strong>文件传输</strong><span id="transfer-summary"></span></div><button class="icon-button" data-clear-transfers>${icon('close')}</button></header><div id="transfer-list" class="transfer-list"></div></aside>
    <div id="context-menu" class="context-menu" role="menu" hidden><header><strong id="context-name"></strong><small id="context-type"></small></header><button data-context-action="open">${icon('open')}<span>打开</span></button><button data-context-action="download">${icon('download')}<span>下载</span></button><i></i><button data-context-action="rename">${icon('rename')}<span>重命名</span></button><button data-context-action="copy">${icon('copy')}<span>复制</span></button><button data-context-action="cut">${icon('cut')}<span>剪切</span></button><button class="danger" data-context-action="delete">${icon('trash')}<span>删除</span></button><i></i><button data-context-action="favorite">${icon('star')}<span>添加到侧边栏</span></button></div>
    <div id="toast" class="toast"></div>
  </div>`;
document.body.classList.toggle('mobile-app', usingMobileReceiver());

const fileList = document.querySelector<HTMLTableSectionElement>('#file-list')!;
const fileGrid = document.querySelector<HTMLDivElement>('#file-grid')!;
const loading = document.querySelector<HTMLDivElement>('#loading')!;
const emptyState = document.querySelector<HTMLDivElement>('#empty-state')!;
const uploadInput = document.querySelector<HTMLInputElement>('#upload-input')!;
const messageList = document.querySelector<HTMLDivElement>('#message-list')!;
const albumGrid = document.querySelector<HTMLDivElement>('#album-grid')!;
const galleryPhotoGrid = document.querySelector<HTMLDivElement>('#gallery-photo-grid')!;
const previewImage = document.querySelector<HTMLImageElement>('#preview-image')!;

previewImage.addEventListener('wheel', (event) => {
  event.preventDefault();
  const bounds = previewImage.getBoundingClientRect();
  if (previewZoom === 1 || event.deltaY < 0) {
    const originX = Math.max(0, Math.min(100, (event.clientX - bounds.left) / bounds.width * 100));
    const originY = Math.max(0, Math.min(100, (event.clientY - bounds.top) / bounds.height * 100));
    previewImage.style.transformOrigin = `${originX}% ${originY}%`;
  }
  previewZoom = Math.max(1, Math.min(8, previewZoom * Math.exp(-event.deltaY * 0.0015)));
  if (previewZoom < 1.01) {
    previewZoom = 1;
    previewPanX = 0;
    previewPanY = 0;
  }
  applyPreviewZoom();
}, { passive: false });

previewImage.addEventListener('pointerdown', (event) => {
  if (previewZoom <= 1 || event.button !== 0) return;
  event.preventDefault();
  previewDragPointerId = event.pointerId;
  previewDragStartX = event.clientX;
  previewDragStartY = event.clientY;
  previewDragOriginX = previewPanX;
  previewDragOriginY = previewPanY;
  previewImage.setPointerCapture(event.pointerId);
  previewImage.classList.add('dragging');
});

previewImage.addEventListener('pointermove', (event) => {
  if (previewDragPointerId !== event.pointerId) return;
  previewPanX = previewDragOriginX + event.clientX - previewDragStartX;
  previewPanY = previewDragOriginY + event.clientY - previewDragStartY;
  applyPreviewZoom();
});

function finishPreviewDrag(event: PointerEvent) {
  if (previewDragPointerId !== event.pointerId) return;
  if (previewImage.hasPointerCapture(event.pointerId)) {
    previewImage.releasePointerCapture(event.pointerId);
  }
  previewDragPointerId = null;
  previewImage.classList.remove('dragging');
}

previewImage.addEventListener('pointerup', finishPreviewDrag);
previewImage.addEventListener('pointercancel', finishPreviewDrag);

previewImage.addEventListener('dblclick', (event) => {
  event.preventDefault();
  resetPreviewZoom();
});

async function api<T>(url: string, options?: RequestInit): Promise<T> {
  const response = await fetch(url, options);
  if (!response.ok) {
    const payload = await response.json().catch(() => ({ error: '请求失败' }));
    throw new Error(payload.error || '请求失败');
  }
  if (response.status === 204) return undefined as T;
  return response.json() as Promise<T>;
}

async function initialize() {
  try {
    const [status, settings] = await Promise.all([api<{ startPath: string }>('/api/status'), api<Settings>('/api/settings')]);
    favorites = settings.favoritePaths;
    uploadConflictPolicy = settings.uploadConflictPolicy;
    syncSortControls();
    renderFavorites();
    fillSettings(settings);
    await loadMessageHistory();
    const initialRoute = routeFromLocation(status.startPath);
    await applyRoute(initialRoute);
    history.replaceState({ route: initialRoute, index: 0 }, '', routeUrl(initialRoute));
    updateRouteControls();
    startMessageSync();
  } catch (error) { showToast(messageOf(error), true); }
}

async function loadDirectory(path = currentPath) {
  loading.hidden = false;
  emptyState.hidden = true;
  fileList.innerHTML = '';
  selected.clear();
  selectionAnchorPath = null;
  mobileRangeStartPath = null;
  renderSelection();
  syncMobileSelectionControls();
  try {
    const params = new URLSearchParams({ path, search, sort, order });
    const data = await api<FileResponse>(`/api/files?${params}`);
    currentPath = data.path;
    entries = data.entries;
    skippedEntries = data.skippedEntries ?? 0;
    renderBreadcrumbs();
    renderEntries();
    renderClipboard();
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
      const changed = payload.messages.length !== messages.length
        || payload.messages.some((message, index) => message.id !== messages[index]?.id);
      messages = payload.messages;
      lastMessageId = messages.length ? messages[messages.length - 1].id : 0;
      if (changed) {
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
      <div class="message-body">${renderMessageContent(message.content)}</div>
      <footer><span>${message.source === 'web' ? '网页' : '手机'}</span><time>${formatMessageTime(message.createdAt)}</time></footer>
    </article>`).join('');
  if (nearBottom || messages.length <= 200) {
    requestAnimationFrame(() => { messageList.scrollTop = messageList.scrollHeight; });
  }
}

async function loadGalleryAlbums(force = false) {
  if (galleryLoaded && !force) {
    renderGalleryAlbums();
    return;
  }
  setGalleryLoading(true);
  try {
    const result = await api<{ albums: GalleryAlbum[] }>('/api/gallery/albums');
    galleryAlbums = result.albums;
    galleryLoaded = true;
    renderGalleryAlbums();
  } catch (error) {
    showToast(messageOf(error), true);
    showGalleryEmpty(true);
  } finally {
    setGalleryLoading(false);
  }
}

function renderGalleryAlbums() {
  galleryShowingAll = false;
  gallerySelected.clear();
  renderGallerySelection();
  document.querySelector('#gallery-title')!.textContent = '全部相册';
  document.querySelector('#gallery-subtitle')!.textContent = `${galleryAlbums.length} 个相册`;
  document.querySelector<HTMLButtonElement>('#gallery-back')!.hidden = true;
  document.querySelector<HTMLButtonElement>('#gallery-select-all')!.hidden = true;
  galleryPhotoGrid.hidden = true;
  albumGrid.hidden = false;
  showGalleryEmpty(galleryAlbums.length === 0);
  const totalPhotos = galleryAlbums.reduce((total, album) => total + album.count, 0);
  const allPhotosAlbum = galleryAlbums.length
    ? `<button class="album-item all-photos" data-album-id="__all__" data-album-name="全部图片">
        <span class="album-cover"><img loading="lazy" src="/api/gallery/thumbnail?id=${galleryAlbums[0].coverId}" alt="全部图片" /><i>${icon('image')}</i></span>
        <span class="album-caption"><strong>全部图片</strong><small>${totalPhotos} 张照片 · 按日期查看</small></span>
      </button>`
    : '';
  albumGrid.innerHTML = allPhotosAlbum + galleryAlbums.map((album) => `
    <button class="album-item" data-album-id="${escapeHtml(album.id)}" data-album-name="${escapeHtml(album.name)}">
      <span class="album-cover"><img loading="lazy" src="/api/gallery/thumbnail?id=${album.coverId}" alt="${escapeHtml(album.name)}" /></span>
      <span class="album-caption"><strong>${escapeHtml(album.name)}</strong><small>${album.count} 张照片</small></span>
    </button>`).join('');
}

async function loadGalleryPhotos(albumId: string, albumName: string) {
  setGalleryLoading(true);
  try {
    galleryShowingAll = albumId === '__all__';
    const endpoint = galleryShowingAll
      ? '/api/gallery/photos'
      : `/api/gallery/photos?albumId=${encodeURIComponent(albumId)}`;
    const result = await api<{ photos: GalleryPhoto[] }>(endpoint);
    galleryPhotos = result.photos;
    gallerySelected.clear();
    renderGallerySelection();
    document.querySelector('#gallery-title')!.textContent = albumName;
    document.querySelector('#gallery-subtitle')!.textContent = `${galleryPhotos.length} 张照片`;
    document.querySelector<HTMLButtonElement>('#gallery-back')!.hidden = false;
    document.querySelector<HTMLButtonElement>('#gallery-select-all')!.hidden = false;
    albumGrid.hidden = true;
    galleryPhotoGrid.hidden = false;
    showGalleryEmpty(galleryPhotos.length === 0);
    renderGalleryPhotos();
  } catch (error) {
    showToast(messageOf(error), true);
  } finally {
    setGalleryLoading(false);
  }
}

function renderGalleryPhotos() {
  const renderPhoto = (photo: GalleryPhoto) => `
    <article class="gallery-photo ${gallerySelected.has(photo.id) ? 'selected' : ''}">
      <label class="gallery-check"><input type="checkbox" data-gallery-select="${photo.id}" ${gallerySelected.has(photo.id) ? 'checked' : ''} /></label>
      <button data-gallery-photo="${photo.id}" data-gallery-name="${escapeHtml(photo.name)}">
        <img loading="lazy" src="/api/gallery/thumbnail?id=${photo.id}" alt="${escapeHtml(photo.name)}" />
        <span><strong>${escapeHtml(photo.name)}</strong><small>${photo.width} × ${photo.height} · ${formatBytes(photo.size)}</small></span>
      </button>
    </article>`;
  galleryPhotoGrid.classList.toggle('grouped', galleryShowingAll);
  if (galleryShowingAll) {
    const groups = new Map<string, GalleryPhoto[]>();
    galleryPhotos.forEach((photo) => {
      const key = galleryDateKey(photo.modifiedAt);
      const group = groups.get(key) ?? [];
      group.push(photo);
      groups.set(key, group);
    });
    galleryPhotoGrid.innerHTML = [...groups.entries()].map(([key, photos]) => `
      <section class="gallery-day">
        <header><div><h2>${formatGalleryDay(key)}</h2><span>${photos.length} 张</span></div><button data-select-gallery-day="${key}">选择当天</button></header>
        <div class="gallery-day-grid">${photos.map(renderPhoto).join('')}</div>
      </section>`).join('');
  } else {
    galleryPhotoGrid.innerHTML = galleryPhotos.map(renderPhoto).join('');
  }
  const selectAll = document.querySelector<HTMLButtonElement>('#gallery-select-all')!;
  selectAll.textContent = galleryPhotos.length > 0 && gallerySelected.size === galleryPhotos.length ? '取消全选' : '全选照片';
}

function renderGallerySelection() {
  document.querySelector<HTMLDivElement>('#gallery-selection-bar')!.hidden = gallerySelected.size === 0;
  document.querySelector('#gallery-selected-count')!.textContent = String(gallerySelected.size);
}

function setGalleryLoading(value: boolean) {
  document.querySelector<HTMLDivElement>('#gallery-loading')!.hidden = !value;
}

function showGalleryEmpty(value: boolean) {
  document.querySelector<HTMLDivElement>('#gallery-empty')!.hidden = !value;
}

function toggleGalleryDay(dayKey: string) {
  const dayIds = galleryPhotos
    .filter((photo) => galleryDateKey(photo.modifiedAt) === dayKey)
    .map((photo) => photo.id);
  const allSelected = dayIds.every((id) => gallerySelected.has(id));
  dayIds.forEach((id) => allSelected ? gallerySelected.delete(id) : gallerySelected.add(id));
  renderGalleryPhotos();
  renderGallerySelection();
}

function renderEntries() {
  document.querySelector('#directory-title')!.textContent = currentPath === '/' ? '手机存储' : basename(currentPath);
  document.querySelector('#entry-count')!.textContent = `${entries.length} 个项目 · 当前目录内搜索${skippedEntries ? ` · ${skippedEntries} 个不可读项目已隐藏` : ''}`;
  emptyState.hidden = entries.length !== 0;
  fileList.innerHTML = entries.map((entry) => `
    <tr data-entry-path="${escapeHtml(entry.path)}" class="${selected.has(entry.path) ? 'selected' : ''} ${mobileRangeStartPath === entry.path ? 'range-anchor' : ''}"><td class="check-cell"><input type="checkbox" data-select="${escapeHtml(entry.path)}" ${selected.has(entry.path) ? 'checked' : ''} /></td>
    <td><button class="file-name"><span class="file-icon ${entry.isDirectory ? 'folder' : entry.isImage ? 'image' : ''}">${icon(entry.isDirectory ? 'folder' : entry.isImage ? 'image' : 'file')}</span><span><strong>${escapeHtml(entry.name)}</strong><small>${entry.isDirectory ? '文件夹' : extensionLabel(entry.name)}</small></span></button></td>
    <td class="muted">${formatDate(entry.modifiedAt)}</td><td class="muted">${entry.isDirectory ? '—' : formatBytes(entry.size)}</td>
    <td class="row-actions">${!entry.isDirectory ? `<a class="icon-button" data-download="${escapeHtml(entry.path)}" href="/api/download?path=${encodeURIComponent(entry.path)}">${icon('download')}</a>` : ''}<span>›</span></td></tr>`).join('');
  fileGrid.innerHTML = entries.map((entry) => `
    <article data-entry-path="${escapeHtml(entry.path)}" class="grid-item ${selected.has(entry.path) ? 'selected' : ''} ${mobileRangeStartPath === entry.path ? 'range-anchor' : ''}">
      <label class="grid-check"><input type="checkbox" data-select="${escapeHtml(entry.path)}" ${selected.has(entry.path) ? 'checked' : ''} /></label>
      <button class="grid-preview">
        ${entry.isImage
          ? `<img loading="lazy" decoding="async" fetchpriority="low" src="/api/thumbnail?path=${encodeURIComponent(entry.path)}&v=${encodeURIComponent(entry.modifiedAt)}" alt="${escapeHtml(entry.name)}" />`
          : `<span class="grid-placeholder ${entry.isDirectory ? 'folder' : ''}">${icon(entry.isDirectory ? 'folder' : 'file')}<small>${entry.isDirectory ? '目录' : extensionLabel(entry.name).replace(' 文件', '')}</small></span>`}
      </button>
      <div class="grid-caption"><div><strong title="${escapeHtml(entry.name)}">${escapeHtml(entry.name)}</strong><small>${entry.isDirectory ? '文件夹' : `${formatBytes(entry.size)} · ${formatDate(entry.modifiedAt)}`}</small></div>${!entry.isDirectory ? `<a class="icon-button" data-download="${escapeHtml(entry.path)}" href="/api/download?path=${encodeURIComponent(entry.path)}">${icon('download')}</a>` : ''}</div>
    </article>`).join('');
  renderLayout();
  const all = document.querySelector<HTMLInputElement>('#select-all')!;
  all.checked = entries.length > 0 && selected.size === entries.length;
  all.indeterminate = selected.size > 0 && selected.size < entries.length;
  updateClipboardVisuals();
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

function isMobileViewport() {
  return window.matchMedia('(max-width: 560px)').matches;
}

function syncMobileSelectionControls() {
  const trigger = document.querySelector<HTMLButtonElement>('[data-mobile-selection-trigger]')!;
  trigger.hidden = currentView !== 'files';
  trigger.classList.toggle('active', mobileSelectionMode !== 'normal');
  const triggerLabel = trigger.querySelector('span');
  if (triggerLabel) {
    triggerLabel.textContent = mobileSelectionMode === 'free'
      ? '自由多选'
      : mobileSelectionMode === 'range'
        ? mobileRangeStartPath == null ? '区间多选' : '选择终点'
        : '多选';
  }
  document.querySelectorAll<HTMLButtonElement>('[data-mobile-selection]').forEach((button) => {
    const mode = button.dataset.mobileSelection as Exclude<MobileSelectionMode, 'normal'>;
    const active = currentView === 'files' && mobileSelectionMode === mode;
    button.classList.toggle('active', active);
    button.setAttribute('aria-pressed', String(active));
  });
  if (currentView !== 'files') setMobileSelectionPopup(false);
}

function setMobileSelectionPopup(open: boolean) {
  const popup = document.querySelector<HTMLDivElement>('#mobile-selection-popup')!;
  const trigger = document.querySelector<HTMLButtonElement>('[data-mobile-selection-trigger]')!;
  popup.hidden = !open;
  trigger.setAttribute('aria-expanded', String(open));
  trigger.classList.toggle('popup-open', open);
}

function setMobileSelectionMode(mode: Exclude<MobileSelectionMode, 'normal'>) {
  mobileSelectionMode = mobileSelectionMode === mode ? 'normal' : mode;
  mobileRangeStartPath = null;
  selectionAnchorPath = null;
  setMobileSelectionPopup(false);
  updateFileSelectionVisuals();
  syncMobileSelectionControls();
}

function selectEntry(path: string, event: MouseEvent) {
  if (isMobileViewport() && mobileSelectionMode === 'free') {
    selected.has(path) ? selected.delete(path) : selected.add(path);
    selectionAnchorPath = path;
    return;
  }
  if (isMobileViewport() && mobileSelectionMode === 'range') {
    if (mobileRangeStartPath == null) {
      mobileRangeStartPath = path;
      selected.add(path);
      selectionAnchorPath = path;
      syncMobileSelectionControls();
      return;
    }
    const anchorIndex = entries.findIndex((entry) => entry.path === mobileRangeStartPath);
    const targetIndex = entries.findIndex((entry) => entry.path === path);
    if (anchorIndex >= 0 && targetIndex >= 0) {
      const rangeStart = Math.min(anchorIndex, targetIndex);
      const rangeEnd = Math.max(anchorIndex, targetIndex);
      entries.slice(rangeStart, rangeEnd + 1).forEach((entry) => selected.add(entry.path));
    }
    selectionAnchorPath = path;
    mobileRangeStartPath = null;
    syncMobileSelectionControls();
    return;
  }
  const appendSelection = event.ctrlKey || event.metaKey;
  const anchorIndex = selectionAnchorPath == null
    ? -1
    : entries.findIndex((entry) => entry.path === selectionAnchorPath);
  const targetIndex = entries.findIndex((entry) => entry.path === path);
  if (event.shiftKey && anchorIndex >= 0 && targetIndex >= 0) {
    const rangeStart = Math.min(anchorIndex, targetIndex);
    const rangeEnd = Math.max(anchorIndex, targetIndex);
    const rangePaths = entries.slice(rangeStart, rangeEnd + 1).map((entry) => entry.path);
    selected = appendSelection
      ? new Set<string>([...selected, ...rangePaths])
      : new Set<string>(rangePaths);
  } else if (appendSelection) {
    selected.has(path) ? selected.delete(path) : selected.add(path);
    selectionAnchorPath = path;
  } else {
    selected = new Set<string>([path]);
    selectionAnchorPath = path;
  }
}

function updateFileSelectionVisuals() {
  document.querySelectorAll<HTMLInputElement>('[data-select]').forEach((input) => {
    const isSelected = selected.has(input.dataset.select!);
    input.checked = isSelected;
    const entryItem = input.closest<HTMLElement>('[data-entry-path]');
    entryItem?.classList.toggle('selected', isSelected);
    entryItem?.classList.toggle('range-anchor', input.dataset.select === mobileRangeStartPath);
  });
  const selectAll = document.querySelector<HTMLInputElement>('#select-all')!;
  selectAll.checked = entries.length > 0 && selected.size === entries.length;
  selectAll.indeterminate = selected.size > 0 && selected.size < entries.length;
}

async function uploadFiles(files: FileList | File[]) {
  const fileArray = Array.from(files);
  if (!fileArray.length) return;
  let transferTask: TransferTask | null = null;
  try {
    const preflight = await api<{ conflicts: UploadConflict[] }>('/api/upload/conflicts', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ path: currentPath, names: fileArray.map((file) => file.name) }),
    });
    const decisions = await resolveUploadConflicts(preflight.conflicts);
    if (decisions == null) return;
    const groups: Record<UploadDecision, File[]> = { overwrite: [], rename: [], skip: [] };
    fileArray.forEach((file, index) => groups[decisions.get(index) ?? 'overwrite'].push(file));
    const uploadFiles = [...groups.overwrite, ...groups.rename];
    if (!uploadFiles.length) {
      showToast(`已跳过 ${groups.skip.length} 个同名文件`);
      return;
    }
    const totalBytes = uploadFiles.reduce((total, file) => total + file.size, 0);
    const task = createTransferTask(`上传 ${uploadFiles.length} 个文件`, currentPath, totalBytes);
    transferTask = task;
    let completedBytes = 0;
    let uploadedCount = 0;
    let serverSkipped = 0;
    let renamedCount = 0;
    for (const policy of ['overwrite', 'rename'] as UploadDecision[]) {
      const group = groups[policy];
      if (!group.length) continue;
      const result = await uploadGroup(group, policy, task, completedBytes);
      completedBytes += group.reduce((total, file) => total + file.size, 0);
      uploadedCount += result.uploaded.length;
      serverSkipped += result.skipped.length;
      renamedCount += result.renamed.length;
    }
    finishTransferTask(task, `完成 · ${uploadedCount} 个已上传${renamedCount ? ` · ${renamedCount} 个已重命名` : ''}${groups.skip.length + serverSkipped ? ` · ${groups.skip.length + serverSkipped} 个已跳过` : ''}`);
    showToast(`已上传 ${uploadedCount} 个文件`);
    await loadDirectory();
  } catch (error) {
    if (transferTask) failTransferTask(transferTask, messageOf(error));
    showToast(messageOf(error), true);
  }
}

async function downloadSelected(mode: 'separate' | 'zip') {
  try {
    const paths = [...selected];
    if (mode === 'separate') {
      const result = await api<{ downloads: string[] }>('/api/download/batch', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ paths, mode }),
      });
      for (let index = 0; index < result.downloads.length; index++) {
        await downloadWithProgress(result.downloads[index], basename(paths[index]) || `文件-${index + 1}`, basename(paths[index]) || '下载文件');
      }
      showToast(usingMobileReceiver() ? `已加入 ${result.downloads.length} 个接收任务` : `已下载 ${result.downloads.length} 个文件`);
      return;
    }
    await downloadWithProgress('/api/download/batch', `手机文件-${Date.now()}.zip`, '打包下载文件', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ paths, mode }),
    });
    showToast(usingMobileReceiver() ? 'ZIP 已加入手机接收任务' : 'ZIP 压缩包已下载');
  } catch (error) { showToast(messageOf(error), true); }
}

async function downloadGallerySelected(mode: 'separate' | 'zip') {
  try {
    if (mode === 'separate') {
      const result = await api<{ downloads: string[] }>('/api/gallery/download/batch', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ ids: [...gallerySelected], mode }),
      });
      const ids = [...gallerySelected];
      for (let index = 0; index < result.downloads.length; index++) {
        const photo = galleryPhotos.find((item) => item.id === ids[index]);
        await downloadWithProgress(result.downloads[index], photo?.name ?? `照片-${index + 1}.jpg`, photo?.name ?? '下载照片');
      }
      showToast(usingMobileReceiver() ? `已加入 ${result.downloads.length} 个接收任务` : `已下载 ${result.downloads.length} 张照片`);
      return;
    }
    await downloadWithProgress('/api/gallery/download/batch', `手机相册-${Date.now()}.zip`, '打包下载照片', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ ids: [...gallerySelected], mode }),
    });
    showToast(usingMobileReceiver() ? '相册 ZIP 已加入手机接收任务' : '相册 ZIP 已下载');
  } catch (error) {
    showToast(messageOf(error), true);
  }
}

async function uploadGroup(
  files: File[],
  policy: UploadDecision,
  task: TransferTask,
  completedBytes: number,
) {
  const form = new FormData();
  files.forEach((file) => form.append('files', file, file.name));
  return new Promise<{ uploaded: string[]; skipped: string[]; renamed: Array<{ from: string; to: string }> }>((resolve, reject) => {
    const request = new XMLHttpRequest();
    request.open('POST', `/api/upload?path=${encodeURIComponent(currentPath)}&policy=${policy}`);
    request.upload.onprogress = (event) => updateTransferTask(task, completedBytes + event.loaded, task.total);
    request.onerror = () => reject(new Error('上传连接中断'));
    request.onload = () => {
      const payload = JSON.parse(request.responseText || '{}');
      if (request.status >= 200 && request.status < 300) resolve(payload);
      else reject(new Error(payload.error || '上传失败'));
    };
    request.send(form);
  });
}

async function downloadWithProgress(url: string, filename: string, label: string, options?: RequestInit) {
  if (usingMobileReceiver()) {
    window.FileTransferMobile!.postMessage(JSON.stringify({
      type: 'download',
      url: new URL(url, window.location.href).href,
      filename,
      label,
      method: options?.method ?? 'GET',
      headers: Object.fromEntries(new Headers(options?.headers).entries()),
      body: typeof options?.body === 'string' ? options.body : null,
    }));
    return;
  }
  const task = createTransferTask(label, filename, 0);
  try {
    const blob = await new Promise<Blob>((resolve, reject) => {
      const request = new XMLHttpRequest();
      request.open(options?.method ?? 'GET', url);
      Object.entries(options?.headers ?? {}).forEach(([name, value]) => request.setRequestHeader(name, String(value)));
      request.responseType = 'blob';
      request.onprogress = (event) => updateTransferTask(task, event.loaded, event.lengthComputable ? event.total : 0);
      request.onerror = () => reject(new Error('下载连接中断'));
      request.onload = async () => {
        if (request.status >= 200 && request.status < 300) resolve(request.response);
        else {
          const text = await request.response.text().catch(() => '');
          let message = '下载失败';
          try { message = JSON.parse(text)?.error || message; } catch (_) { /* 使用默认错误 */ }
          reject(new Error(message));
        }
      };
      request.send(options?.body as XMLHttpRequestBodyInit | null | undefined);
    });
    const objectUrl = URL.createObjectURL(blob);
    triggerDownload(objectUrl, filename);
    setTimeout(() => URL.revokeObjectURL(objectUrl), 1000);
    finishTransferTask(task, `完成 · ${formatBytes(blob.size)}`);
  } catch (error) {
    failTransferTask(task, messageOf(error));
    throw error;
  }
}

function usingMobileReceiver() {
  return window.FileTransferMobile?.postMessage != null;
}

function resolveUploadConflicts(conflicts: UploadConflict[]) {
  if (!conflicts.length) return Promise.resolve(new Map<number, UploadDecision>());
  if (uploadConflictPolicy !== 'ask') {
    return Promise.resolve(new Map(conflicts.map((conflict) => [conflict.index, uploadConflictPolicy as UploadDecision])));
  }
  return new Promise<Map<number, UploadDecision> | null>((resolve) => {
    conflictSession = { conflicts, cursor: 0, decisions: new Map(), resolve };
    document.querySelector<HTMLDivElement>('#conflict-dialog')!.hidden = false;
    renderConflictDialog();
  });
}

function renderConflictDialog() {
  if (!conflictSession) return;
  const conflict = conflictSession.conflicts[conflictSession.cursor];
  document.querySelector('#conflict-name')!.textContent = conflict.name;
  document.querySelector('#conflict-position')!.textContent = `${conflictSession.cursor + 1} / ${conflictSession.conflicts.length}`;
  document.querySelector<HTMLElement>('#conflict-progress-bar')!.style.width = `${((conflictSession.cursor + 1) / conflictSession.conflicts.length) * 100}%`;
  const overwrite = document.querySelector<HTMLButtonElement>('[data-conflict-choice="overwrite"]')!;
  overwrite.disabled = conflict.isDirectory;
  overwrite.querySelector('small')!.textContent = conflict.isDirectory ? '同名文件夹无法覆盖' : '替换这个文件';
}

function chooseConflict(decision: UploadDecision, applyToAll: boolean) {
  if (!conflictSession) return;
  if (applyToAll) {
    for (let index = conflictSession.cursor; index < conflictSession.conflicts.length; index++) {
      conflictSession.decisions.set(conflictSession.conflicts[index].index, decision);
    }
    finishConflictSession(conflictSession.decisions);
    return;
  }
  conflictSession.decisions.set(conflictSession.conflicts[conflictSession.cursor].index, decision);
  conflictSession.cursor += 1;
  if (conflictSession.cursor >= conflictSession.conflicts.length) finishConflictSession(conflictSession.decisions);
  else renderConflictDialog();
}

function finishConflictSession(result: Map<number, UploadDecision> | null) {
  const session = conflictSession;
  conflictSession = null;
  document.querySelector<HTMLDivElement>('#conflict-dialog')!.hidden = true;
  session?.resolve(result);
}

function createTransferTask(label: string, detail: string, total: number) {
  const task: TransferTask = {
    id: ++transferSequence,
    label,
    detail,
    loaded: 0,
    total,
    status: 'running',
  };
  transferTasks.unshift(task);
  transferTasks = transferTasks.slice(0, 8);
  renderTransfers();
  return task;
}

function updateTransferTask(task: TransferTask, loaded: number, total: number) {
  task.loaded = loaded;
  if (total > 0) task.total = total;
  renderTransfers();
}

function finishTransferTask(task: TransferTask, detail: string) {
  task.status = 'done';
  task.loaded = task.total || task.loaded;
  task.detail = detail;
  renderTransfers();
}

function failTransferTask(task: TransferTask, message: string) {
  task.status = 'error';
  task.detail = message;
  renderTransfers();
}

function renderTransfers() {
  const panel = document.querySelector<HTMLElement>('#transfer-panel')!;
  panel.hidden = transferTasks.length === 0;
  const running = transferTasks.filter((task) => task.status === 'running').length;
  document.querySelector('#transfer-summary')!.textContent = running ? `${running} 个任务进行中` : '传输已完成';
  document.querySelector('#transfer-list')!.innerHTML = transferTasks.map((task) => {
    const percent = task.total > 0 ? Math.min(100, Math.round(task.loaded / task.total * 100)) : 0;
    const progress = task.total > 0 ? `${percent}%` : task.status === 'running' ? '传输中' : '';
    return `<article class="transfer-item ${task.status}"><div><strong>${escapeHtml(task.label)}</strong><span>${escapeHtml(task.detail)}</span></div><em>${progress}</em><i class="transfer-track ${task.total > 0 ? '' : 'indeterminate'}"><b style="width:${percent}%"></b></i></article>`;
  }).join('');
}

function triggerDownload(url: string, name?: string) {
  const anchor = document.createElement('a');
  anchor.href = url;
  if (name) anchor.download = name;
  document.body.append(anchor);
  anchor.click();
  anchor.remove();
}

async function addFavorite(path = currentPath) {
  try {
    const result = await api<{ favoritePaths: string[] }>('/api/favorites', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ path }),
    });
    favorites = result.favoritePaths;
    renderFavorites();
    showToast('已添加到常用目录');
  } catch (error) { showToast(messageOf(error), true); }
}

function openEntry(entry: FileEntry) {
  if (entry.isDirectory) {
    void navigate({ view: 'files', path: entry.path });
  } else if (entry.isImage) {
    showPreview(entry);
  } else {
    window.open(`/api/open?path=${encodeURIComponent(entry.path)}`, '_blank', 'noopener');
  }
}

async function downloadEntry(entry: FileEntry) {
  if (!entry.isDirectory) {
    await downloadWithProgress(
      `/api/download?path=${encodeURIComponent(entry.path)}`,
      entry.name,
      entry.name,
    );
    return;
  }
  await downloadWithProgress(
    '/api/download/batch',
    `${entry.name}.zip`,
    `打包 ${entry.name}`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ paths: [entry.path], mode: 'zip' }),
    },
  );
}

function setClipboard(entry: FileEntry, operation: 'copy' | 'move') {
  clipboard = { entry, operation };
  renderClipboard();
  updateClipboardVisuals();
  showToast(operation === 'copy' ? `已复制“${entry.name}”` : `已剪切“${entry.name}”`);
}

function clearClipboard() {
  clipboard = null;
  renderClipboard();
  updateClipboardVisuals();
}

function renderClipboard() {
  const bar = document.querySelector<HTMLDivElement>('#clipboard-bar')!;
  bar.hidden = clipboard == null || currentView !== 'files';
  if (!clipboard) return;
  document.querySelector('#clipboard-title')!.textContent = clipboard.entry.name;
  document.querySelector('#clipboard-detail')!.textContent =
    `${clipboard.operation === 'copy' ? '复制' : '剪切'} · 粘贴到 ${currentPath}`;
  bar.querySelector('.clipboard-icon')!.innerHTML = icon(clipboard.operation === 'copy' ? 'copy' : 'cut');
}

function updateClipboardVisuals() {
  document.querySelectorAll<HTMLElement>('[data-entry-path]').forEach((element) => {
    element.classList.toggle(
      'cut-pending',
      clipboard?.operation === 'move' && element.dataset.entryPath === clipboard.entry.path,
    );
  });
}

async function pasteClipboard() {
  if (!clipboard) return;
  const currentClipboard = clipboard;
  try {
    const result = await api<{ path: string }>('/api/entries/transfer', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        sourcePath: currentClipboard.entry.path,
        destinationPath: currentPath,
        operation: currentClipboard.operation,
      }),
    });
    if (currentClipboard.operation === 'move') {
      replaceFavoritePrefix(currentClipboard.entry.path, result.path);
      clearClipboard();
    }
    showToast(currentClipboard.operation === 'copy' ? '复制完成' : '移动完成');
    await loadDirectory();
  } catch (error) {
    showToast(messageOf(error), true);
  }
}

function openRenameDialog(entry: FileEntry) {
  renameEntry = entry;
  document.querySelector('#rename-current-name')!.textContent = entry.name;
  const input = document.querySelector<HTMLInputElement>('#rename-name')!;
  input.value = entry.name;
  document.querySelector<HTMLDivElement>('#rename-dialog')!.hidden = false;
  window.setTimeout(() => {
    input.focus();
    const extensionIndex = entry.isDirectory ? -1 : entry.name.lastIndexOf('.');
    input.setSelectionRange(0, extensionIndex > 0 ? extensionIndex : entry.name.length);
  }, 30);
}

function closeRenameDialog() {
  renameEntry = null;
  document.querySelector<HTMLDivElement>('#rename-dialog')!.hidden = true;
}

function openDeleteDialog(entry: FileEntry) {
  deleteEntry = entry;
  document.querySelector('#delete-name')!.textContent = entry.name;
  document.querySelector('#delete-description')!.textContent = entry.isDirectory
    ? ' 文件夹及其中的所有内容将被永久删除。'
    : ' 将被永久删除。';
  document.querySelector<HTMLDivElement>('#delete-dialog')!.hidden = false;
}

function closeDeleteDialog() {
  deleteEntry = null;
  document.querySelector<HTMLDivElement>('#delete-dialog')!.hidden = true;
}

function replaceFavoritePrefix(sourcePath: string, targetPath: string | null) {
  favorites = favorites
    .filter((favorite) => targetPath != null || (favorite !== sourcePath && !favorite.startsWith(`${sourcePath}/`)))
    .map((favorite) => favorite === sourcePath || favorite.startsWith(`${sourcePath}/`)
      ? `${targetPath}${favorite.slice(sourcePath.length)}`
      : favorite);
  renderFavorites();
}

function showContextMenu(event: MouseEvent, entry: FileEntry) {
  event.preventDefault();
  if (!selected.has(entry.path)) {
    selected = new Set<string>([entry.path]);
    selectionAnchorPath = entry.path;
    updateFileSelectionVisuals();
    renderSelection();
  }
  contextEntry = entry;
  const menu = document.querySelector<HTMLDivElement>('#context-menu')!;
  document.querySelector('#context-name')!.textContent = entry.name;
  document.querySelector('#context-type')!.textContent = entry.isDirectory
    ? '文件夹'
    : `${extensionLabel(entry.name)} · ${formatBytes(entry.size)}`;
  const favoriteButton = menu.querySelector<HTMLButtonElement>('[data-context-action="favorite"]')!;
  favoriteButton.disabled = !entry.isDirectory || favorites.includes(entry.path);
  favoriteButton.title = !entry.isDirectory
    ? '只有文件夹可以添加到侧边栏'
    : favorites.includes(entry.path) ? '已经在侧边栏中' : '';
  menu.hidden = false;
  menu.style.left = '0px';
  menu.style.top = '0px';
  const bounds = menu.getBoundingClientRect();
  const left = Math.max(10, Math.min(event.clientX, window.innerWidth - bounds.width - 10));
  const top = Math.max(10, Math.min(event.clientY, window.innerHeight - bounds.height - 10));
  menu.style.left = `${left}px`;
  menu.style.top = `${top}px`;
}

function closeContextMenu() {
  contextEntry = null;
  document.querySelector<HTMLDivElement>('#context-menu')!.hidden = true;
}

function handleContextAction(action: string) {
  const entry = contextEntry;
  closeContextMenu();
  if (!entry) return;
  switch (action) {
    case 'open':
      openEntry(entry);
      break;
    case 'download':
      void downloadEntry(entry).catch((error) => showToast(messageOf(error), true));
      break;
    case 'rename':
      openRenameDialog(entry);
      break;
    case 'copy':
      setClipboard(entry, 'copy');
      break;
    case 'cut':
      setClipboard(entry, 'move');
      break;
    case 'delete':
      openDeleteDialog(entry);
      break;
    case 'favorite':
      if (entry.isDirectory) void addFavorite(entry.path);
      break;
  }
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
  document.querySelector<HTMLInputElement>('#local-host-name')!.value = settings.localHostName || 'fs';
  uploadConflictPolicy = settings.uploadConflictPolicy || 'ask';
  document.querySelector<HTMLInputElement>(`input[name="upload-conflict-policy"][value="${uploadConflictPolicy}"]`)!.checked = true;
  toggleDefaultPath();
}

function toggleDefaultPath() {
  const useLast = document.querySelector<HTMLInputElement>('input[name="start-mode"]:checked')?.value === 'last';
  document.querySelector<HTMLInputElement>('#default-path')!.disabled = useLast;
}

function showView(view: AppView) {
  currentView = view;
  document.querySelector<HTMLElement>('#files-view')!.hidden = view !== 'files';
  document.querySelector<HTMLElement>('#gallery-view')!.hidden = view !== 'gallery';
  document.querySelector<HTMLElement>('#messages-view')!.hidden = view !== 'messages';
  document.querySelector<HTMLElement>('#settings-view')!.hidden = view !== 'settings';
  document.querySelector<HTMLDivElement>('#selection-bar')!.hidden = view !== 'files' || selected.size === 0;
  document.querySelector<HTMLDivElement>('#gallery-selection-bar')!.hidden = view !== 'gallery' || gallerySelected.size === 0;
  document.querySelectorAll<HTMLElement>('[data-view]').forEach((item) => item.classList.toggle('active', item.dataset.view === view));
  syncMobileSelectionControls();
  if (view === 'messages') renderMessages();
  renderClipboard();
  updateRouteLocation();
}

function routeFromLocation(startPath: string): AppRoute {
  const url = new URL(window.location.href);
  if (url.pathname === '/gallery/album') {
    return {
      view: 'gallery',
      albumId: url.searchParams.get('id') ?? '',
      albumName: url.searchParams.get('name') ?? '相册',
    };
  }
  if (url.pathname === '/gallery') return { view: 'gallery' };
  if (url.pathname === '/messages') return { view: 'messages' };
  if (url.pathname === '/settings') return { view: 'settings' };
  if (url.pathname === '/files') {
    return { view: 'files', path: url.searchParams.get('path') ?? startPath };
  }
  return { view: 'files', path: startPath };
}

function routeUrl(route: AppRoute) {
  if (route.view === 'files') return `/files?path=${encodeURIComponent(route.path ?? '/')}`;
  if (route.view === 'gallery' && route.albumId != null) {
    return `/gallery/album?id=${encodeURIComponent(route.albumId)}&name=${encodeURIComponent(route.albumName ?? '相册')}`;
  }
  return `/${route.view}`;
}

async function applyRoute(route: AppRoute) {
  routeApplying = true;
  try {
    currentRoute = route;
    showView(route.view);
    if (route.view === 'files') await loadDirectory(route.path ?? '/');
    if (route.view === 'gallery') {
      if (route.albumId != null) await loadGalleryPhotos(route.albumId, route.albumName ?? '相册');
      else await loadGalleryAlbums();
    }
    if (route.view === 'settings') await openSettings();
    updateRouteLocation();
  } finally {
    routeApplying = false;
  }
}

async function navigate(route: AppRoute, replace = false) {
  if (routeApplying) return;
  try {
    await applyRoute(route);
    if (replace) {
      history.replaceState({ route, index: historyIndex }, '', routeUrl(route));
    } else {
      historyIndex += 1;
      maxHistoryIndex = historyIndex;
      history.pushState({ route, index: historyIndex }, '', routeUrl(route));
    }
    updateRouteControls();
  } catch (error) {
    showToast(messageOf(error), true);
  }
}

function updateRouteControls() {
  document.querySelector<HTMLButtonElement>('#route-back')!.disabled = historyIndex <= 0;
  document.querySelector<HTMLButtonElement>('#route-forward')!.disabled = historyIndex >= maxHistoryIndex;
}

function updateRouteLocation() {
  const label = currentView === 'files'
    ? currentPath
    : currentView === 'gallery'
      ? (galleryShowingAll ? '相册 / 全部图片' : document.querySelector('#gallery-title')?.textContent ?? '手机相册')
      : currentView === 'messages' ? '文本消息' : '系统配置';
  document.querySelector('#route-location')!.textContent = label;
}

function setMobileDrawer(open: boolean) {
  const sidebar = document.querySelector<HTMLElement>('.sidebar')!;
  const backdrop = document.querySelector<HTMLButtonElement>('.mobile-drawer-backdrop')!;
  sidebar.classList.toggle('open', open);
  backdrop.hidden = !open;
  if (open) setMobileSelectionPopup(false);
  document.querySelectorAll<HTMLButtonElement>('[data-mobile-menu]').forEach((trigger) => {
    trigger.setAttribute('aria-expanded', String(open));
    trigger.classList.toggle('active', open);
  });
}

function closeMobileDrawer() {
  setMobileDrawer(false);
}

document.addEventListener('contextmenu', (event) => {
  const item = (event.target as HTMLElement).closest<HTMLElement>('[data-entry-path]');
  if (!item || currentView !== 'files') {
    closeContextMenu();
    return;
  }
  const entry = entries.find((candidate) => candidate.path === item.dataset.entryPath);
  if (entry) showContextMenu(event, entry);
});

document.addEventListener('click', (event) => {
  const target = event.target as HTMLElement;
  if (target.closest('[data-exit-app-fullscreen]')) {
    window.FileTransferMobile?.postMessage(JSON.stringify({ type: 'exitFullscreen' }));
    closeMobileDrawer();
    return;
  }
  if (target.closest('[data-mobile-selection-trigger]')) {
    const popup = document.querySelector<HTMLDivElement>('#mobile-selection-popup')!;
    setMobileSelectionPopup(popup.hidden);
    return;
  }
  const mobileSelection = target.closest<HTMLButtonElement>('[data-mobile-selection]');
  if (mobileSelection) {
    setMobileSelectionMode(mobileSelection.dataset.mobileSelection as Exclude<MobileSelectionMode, 'normal'>);
    return;
  }
  setMobileSelectionPopup(false);
  if (target.closest('[data-mobile-menu]')) {
    const sidebar = document.querySelector<HTMLElement>('.sidebar')!;
    setMobileDrawer(!sidebar.classList.contains('open'));
    return;
  }
  if (target.closest('[data-close-mobile-drawer]')) {
    closeMobileDrawer();
    return;
  }
  const contextAction = target.closest<HTMLButtonElement>('[data-context-action]');
  if (contextAction && !contextAction.disabled) {
    handleContextAction(contextAction.dataset.contextAction!);
    return;
  }
  if (!target.closest('#context-menu')) closeContextMenu();
  const entryItem = target.closest<HTMLElement>('[data-entry-path]');
  const isIndependentAction = target.closest('input, a, [data-preview], [data-download]');
  if (entryItem && !isIndependentAction && currentView === 'files') {
    event.preventDefault();
    const path = entryItem.dataset.entryPath!;
    selectEntry(path, event);
    updateFileSelectionVisuals();
    renderSelection();
    return;
  }
  const viewButton = target.closest<HTMLElement>('[data-view]');
  if (viewButton) {
    closeMobileDrawer();
    void navigate({ view: viewButton.dataset.view as AppView, path: currentPath });
  }
  const pathButton = target.closest<HTMLElement>('[data-path]');
  if (pathButton) void navigate({ view: 'files', path: pathButton.dataset.path });
  const favorite = target.closest<HTMLElement>('[data-favorite]');
  if (favorite && Date.now() - favoriteDragEndedAt > 250) {
    closeMobileDrawer();
    void navigate({ view: 'files', path: favorite.dataset.favorite });
  }
  const remove = target.closest<HTMLElement>('[data-remove]');
  if (remove) removeFavorite(remove.dataset.remove!);
  const album = target.closest<HTMLElement>('[data-album-id]');
  if (album) void navigate({ view: 'gallery', albumId: album.dataset.albumId!, albumName: album.dataset.albumName! });
  const galleryPhoto = target.closest<HTMLElement>('[data-gallery-photo]');
  if (galleryPhoto) showGalleryPreview(Number(galleryPhoto.dataset.galleryPhoto), galleryPhoto.dataset.galleryName!);
  const galleryDay = target.closest<HTMLElement>('[data-select-gallery-day]');
  if (galleryDay) toggleGalleryDay(galleryDay.dataset.selectGalleryDay!);
  const directDownload = target.closest<HTMLElement>('[data-download]');
  if (directDownload) {
    event.preventDefault();
    const path = directDownload.dataset.download!;
    void downloadWithProgress(`/api/download?path=${encodeURIComponent(path)}`, basename(path), basename(path))
      .catch((error) => showToast(messageOf(error), true));
  }
  const conflictChoice = target.closest<HTMLButtonElement>('[data-conflict-choice]');
  if (conflictChoice && !conflictChoice.disabled) chooseConflict(conflictChoice.dataset.conflictChoice as UploadDecision, false);
  const conflictAll = target.closest<HTMLButtonElement>('[data-conflict-all]');
  if (conflictAll) chooseConflict(conflictAll.dataset.conflictAll as UploadDecision, true);
  if (target.closest('[data-conflict-cancel]')) finishConflictSession(null);
  if (target.closest('[data-clear-transfers]')) {
    transferTasks = transferTasks.filter((task) => task.status === 'running');
    renderTransfers();
  }
  if (target.closest('[data-upload]')) uploadInput.click();
  if (target.closest('[data-new-folder]')) openFolderDialog();
  if (target.closest('[data-close-folder-dialog]')) closeFolderDialog();
  if (target.closest('[data-close-rename-dialog]')) closeRenameDialog();
  if (target.closest('[data-close-delete-dialog]')) closeDeleteDialog();
  if (target.closest('[data-paste-clipboard]')) void pasteClipboard();
  if (target.closest('[data-clear-clipboard]')) clearClipboard();
  if (target.closest('[data-confirm-delete]')) void confirmDeleteEntry();
  if (target.closest('[data-add-favorite]')) addFavorite();
  if (target.closest('[data-separate]')) downloadSelected('separate');
  if (target.closest('[data-zip]')) downloadSelected('zip');
  if (target.closest('[data-gallery-separate]')) downloadGallerySelected('separate');
  if (target.closest('[data-gallery-zip]')) downloadGallerySelected('zip');
  if (target.closest('[data-gallery-clear]')) {
    gallerySelected.clear();
    renderGalleryPhotos();
    renderGallerySelection();
  }
  if (target.closest('[data-clear]')) {
    selected.clear();
    selectionAnchorPath = null;
    mobileRangeStartPath = null;
    updateFileSelectionVisuals();
    renderSelection();
    syncMobileSelectionControls();
  }
  if (target.closest('[data-preview-previous]')) navigatePreview(-1);
  if (target.closest('[data-preview-next]')) navigatePreview(1);
  if (target.closest('[data-close-preview]')) closePreview();
  if (target.closest('[data-root]')) {
    closeMobileDrawer();
    void navigate({ view: 'files', path: '/' });
  }
  if (target.closest('#sort-trigger')) {
    const menu = document.querySelector<HTMLDivElement>('#sort-menu')!;
    menu.hidden = !menu.hidden;
    document.querySelector('#sort-select')!.classList.toggle('open', !menu.hidden);
  }
  const sortOption = target.closest<HTMLButtonElement>('[data-sort-value]');
  if (sortOption) setSort(sortOption.dataset.sortValue!);
  if (!target.closest('#sort-select')) closeSortMenu();
});

document.addEventListener('dblclick', (event) => {
  const target = event.target as HTMLElement;
  if (target.closest('input, a, [data-preview], [data-download]')) return;
  if (isMobileViewport() && mobileSelectionMode !== 'normal') return;
  const item = target.closest<HTMLElement>('[data-entry-path]');
  if (!item || currentView !== 'files') return;
  event.preventDefault();
  const entry = entries.find((candidate) => candidate.path === item.dataset.entryPath);
  if (entry) openEntry(entry);
});

window.addEventListener('resize', () => {
  closeContextMenu();
  if (window.innerWidth > 560) {
    closeMobileDrawer();
    setMobileSelectionPopup(false);
  }
});
window.addEventListener('blur', closeContextMenu);
document.addEventListener('scroll', closeContextMenu, true);
document.addEventListener('keydown', (event) => {
  const previewOpen = !document.querySelector<HTMLDivElement>('#preview')!.hidden;
  if (previewOpen && (event.key === 'ArrowLeft' || event.key === 'ArrowRight')) {
    event.preventDefault();
    navigatePreview(event.key === 'ArrowLeft' ? -1 : 1);
    return;
  }
  if (event.key === 'Escape') {
    setMobileSelectionPopup(false);
    closeMobileDrawer();
    closeContextMenu();
    closeRenameDialog();
    closeDeleteDialog();
    closePreview();
  }
});

document.querySelector('#gallery-back')!.addEventListener('click', () => void navigate({ view: 'gallery' }));
document.querySelector('#refresh-gallery')!.addEventListener('click', () => {
  if (currentRoute.albumId != null) void loadGalleryPhotos(currentRoute.albumId, currentRoute.albumName ?? '相册');
  else {
    galleryLoaded = false;
    void loadGalleryAlbums(true);
  }
});
document.querySelector('#route-back')!.addEventListener('click', () => history.back());
document.querySelector('#route-forward')!.addEventListener('click', () => history.forward());
window.addEventListener('popstate', (event) => {
  const previousIndex = historyIndex;
  const state = event.state as { route?: AppRoute; index?: number } | null;
  const route = state?.route ?? routeFromLocation(currentPath);
  historyIndex = state?.index ?? 0;
  maxHistoryIndex = Math.max(maxHistoryIndex, previousIndex, historyIndex);
  updateRouteControls();
  void applyRoute(route).catch((error) => showToast(messageOf(error), true));
});
document.querySelector('#gallery-select-all')!.addEventListener('click', () => {
  gallerySelected = gallerySelected.size === galleryPhotos.length
    ? new Set<number>()
    : new Set(galleryPhotos.map((photo) => photo.id));
  renderGalleryPhotos();
  renderGallerySelection();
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
    selectionAnchorPath = target.dataset.select!;
    updateFileSelectionVisuals();
    renderSelection();
  }
  if (target.matches('[data-gallery-select]')) {
    const id = Number(target.dataset.gallerySelect);
    target.checked ? gallerySelected.add(id) : gallerySelected.delete(id);
    renderGalleryPhotos();
    renderGallerySelection();
  }
});

document.querySelector<HTMLInputElement>('#select-all')!.addEventListener('change', (event) => {
  const checked = (event.target as HTMLInputElement).checked;
  selected = checked ? new Set(entries.map((entry) => entry.path)) : new Set();
  selectionAnchorPath = checked ? entries[0]?.path ?? null : null;
  updateFileSelectionVisuals();
  renderSelection();
});

document.querySelector<HTMLInputElement>('#search')!.addEventListener('input', (event) => {
  search = (event.target as HTMLInputElement).value;
  window.clearTimeout(searchTimer);
  searchTimer = window.setTimeout(() => loadDirectory(), 250);
});

document.querySelector('#order')!.addEventListener('click', () => {
  order = order === 'asc' ? 'desc' : 'asc';
  localStorage.setItem('file-order', order);
  syncSortControls();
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
  localStorage.setItem('file-sort', sort);
  syncSortControls();
  closeSortMenu();
  loadDirectory();
}

function syncSortControls() {
  const labels: Record<string, string> = { name: '按名称', modified: '按修改时间', size: '按大小' };
  document.querySelector('#sort-label')!.textContent = labels[sort];
  document.querySelector('#order')!.textContent = order === 'asc' ? '↑' : '↓';
  document.querySelectorAll<HTMLElement>('[data-sort-value]').forEach((option) => {
    option.classList.toggle('active', option.dataset.sortValue === sort);
  });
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
  const localHostName = document.querySelector<HTMLInputElement>('#local-host-name')!.value.trim() || 'fs';
  const conflictPolicy = document.querySelector<HTMLInputElement>('input[name="upload-conflict-policy"]:checked')?.value as UploadConflictPolicy;
  try {
    const settings = await api<Settings>('/api/settings', {
      method: 'PUT',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ restoreLastPath, defaultPath, localHostName, uploadConflictPolicy: conflictPolicy }),
    });
    uploadConflictPolicy = settings.uploadConflictPolicy;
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
  previewItems = entries
    .filter((item) => item.isImage)
    .map((item) => ({
      name: item.name,
      url: `/api/preview?path=${encodeURIComponent(item.path)}`,
      key: item.path,
    }));
  previewIndex = previewItems.findIndex((item) => item.key === entry.path);
  if (previewIndex < 0) return;
  showPreviewItem();
}

function closePreview() {
  document.querySelector<HTMLDivElement>('#preview')!.hidden = true;
  previewImage.src = '';
  resetPreviewZoom();
  previewItems = [];
  previewIndex = -1;
}

function showGalleryPreview(id: number, name: string) {
  previewItems = galleryPhotos.map((photo) => ({
    name: photo.name,
    url: `/api/gallery/image?id=${photo.id}`,
    key: String(photo.id),
  }));
  previewIndex = previewItems.findIndex((item) => item.key === String(id));
  if (previewIndex < 0) {
    previewItems = [{ name, url: `/api/gallery/image?id=${id}`, key: String(id) }];
    previewIndex = 0;
  }
  showPreviewItem();
}

function showPreviewItem() {
  const item = previewItems[previewIndex];
  if (!item) return;
  resetPreviewZoom();
  document.querySelector('#preview-name')!.textContent = item.name;
  previewImage.src = item.url;
  updatePreviewPosition();
  document.querySelector<HTMLButtonElement>('[data-preview-previous]')!.disabled = previewIndex <= 0;
  document.querySelector<HTMLButtonElement>('[data-preview-next]')!.disabled = previewIndex >= previewItems.length - 1;
  document.querySelector<HTMLDivElement>('#preview')!.hidden = false;
  for (const adjacentIndex of [previewIndex - 1, previewIndex + 1]) {
    const adjacent = previewItems[adjacentIndex];
    if (adjacent) new Image().src = adjacent.url;
  }
}

function navigatePreview(direction: -1 | 1) {
  const nextIndex = previewIndex + direction;
  if (nextIndex < 0 || nextIndex >= previewItems.length) return;
  previewIndex = nextIndex;
  showPreviewItem();
}

function applyPreviewZoom() {
  previewImage.style.transform =
    `translate(${previewPanX}px, ${previewPanY}px) scale(${previewZoom})`;
  previewImage.classList.toggle('zoomed', previewZoom > 1);
  updatePreviewPosition();
}

function resetPreviewZoom() {
  previewZoom = 1;
  previewPanX = 0;
  previewPanY = 0;
  previewDragPointerId = null;
  previewImage.style.transform = '';
  previewImage.style.transformOrigin = '50% 50%';
  previewImage.classList.remove('zoomed');
  previewImage.classList.remove('dragging');
  updatePreviewPosition();
}

function updatePreviewPosition() {
  if (previewIndex < 0 || previewItems.length === 0) return;
  document.querySelector('#preview-position')!.textContent =
    `${previewIndex + 1} / ${previewItems.length} · ${Math.round(previewZoom * 100)}%`;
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

document.querySelector<HTMLFormElement>('#rename-form')!.addEventListener('submit', async (event) => {
  event.preventDefault();
  if (!renameEntry) return;
  const currentEntry = renameEntry;
  const input = document.querySelector<HTMLInputElement>('#rename-name')!;
  const button = document.querySelector<HTMLButtonElement>('#rename-button')!;
  const name = input.value.trim();
  if (!name) {
    input.focus();
    showToast('请输入新名称', true);
    return;
  }
  button.disabled = true;
  button.textContent = '保存中…';
  try {
    const result = await api<{ path: string }>('/api/entries/rename', {
      method: 'PUT',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ path: currentEntry.path, name }),
    });
    replaceFavoritePrefix(currentEntry.path, result.path);
    if (clipboard &&
      (clipboard.entry.path === currentEntry.path || clipboard.entry.path.startsWith(`${currentEntry.path}/`))) {
      const updatedPath = `${result.path}${clipboard.entry.path.slice(currentEntry.path.length)}`;
      clipboard.entry = {
        ...clipboard.entry,
        path: updatedPath,
        name: clipboard.entry.path === currentEntry.path ? name : clipboard.entry.name,
      };
      renderClipboard();
    }
    closeRenameDialog();
    showToast(`已重命名为“${name}”`);
    await loadDirectory();
  } catch (error) {
    showToast(messageOf(error), true);
    input.focus();
    input.select();
  } finally {
    button.disabled = false;
    button.textContent = '保存';
  }
});

async function confirmDeleteEntry() {
  if (!deleteEntry) return;
  const currentEntry = deleteEntry;
  const button = document.querySelector<HTMLButtonElement>('#delete-button')!;
  button.disabled = true;
  button.textContent = '删除中…';
  try {
    await api<void>(`/api/entries?path=${encodeURIComponent(currentEntry.path)}`, {
      method: 'DELETE',
    });
    replaceFavoritePrefix(currentEntry.path, null);
    if (clipboard &&
      (clipboard.entry.path === currentEntry.path || clipboard.entry.path.startsWith(`${currentEntry.path}/`))) {
      clearClipboard();
    }
    closeDeleteDialog();
    showToast(`“${currentEntry.name}”已删除`);
    await loadDirectory();
  } catch (error) {
    showToast(messageOf(error), true);
  } finally {
    button.disabled = false;
    button.textContent = '删除';
  }
}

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
function galleryDateKey(value: number) {
  if (!value) return 'unknown';
  const date = new Date(value);
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, '0')}-${String(date.getDate()).padStart(2, '0')}`;
}
function formatGalleryDay(key: string) {
  if (key === 'unknown') return '未知日期';
  const date = new Date(`${key}T00:00:00`);
  const today = new Date();
  const yesterday = new Date(today.getFullYear(), today.getMonth(), today.getDate() - 1);
  if (key === galleryDateKey(today.getTime())) return '今天';
  if (key === galleryDateKey(yesterday.getTime())) return '昨天';
  return new Intl.DateTimeFormat('zh-CN', { year: 'numeric', month: 'long', day: 'numeric', weekday: 'short' }).format(date);
}
function escapeHtml(value: string) { return value.replace(/[&<>'"]/g, (character) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', "'": '&#39;', '"': '&quot;' }[character]!)); }

function renderMessageContent(value: string) {
  const expression = /(?:(?:https?|ftp):\/\/|www\.)[^\s<>{}\[\]]+/gi;
  const trailingCharacters = '.,!?;:，。！？；：)）]】';
  let offset = 0;
  let html = '';
  for (const match of value.matchAll(expression)) {
    const start = match.index ?? 0;
    let link = match[0];
    let trailing = '';
    while (link && trailingCharacters.includes(link[link.length - 1])) {
      trailing = link[link.length - 1] + trailing;
      link = link.slice(0, -1);
    }
    html += escapeHtml(value.slice(offset, start));
    if (link) {
      const href = link.toLowerCase().startsWith('www.') ? `http://${link}` : link;
      html += `<a href="${escapeHtml(href)}" target="_blank" rel="noopener noreferrer">${escapeHtml(link)}</a>`;
    }
    html += escapeHtml(trailing);
    offset = start + match[0].length;
  }
  return html + escapeHtml(value.slice(offset));
}

initialize();
