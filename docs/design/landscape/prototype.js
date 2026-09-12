"use strict";

(() => {
  const $ = (selector, root = document) => root.querySelector(selector);
  const $$ = (selector, root = document) => [...root.querySelectorAll(selector)];
  const frame = $("#app-window");
  const safe = $("#app-safe");
  const overlay = $("#app-overlay");
  const defaults = window.LANDSCAPE_DEFAULTS;
  const storageKey = "baka-landscape-design-v1";
  let tweaks = { ...defaults };
  try {
    const saved = JSON.parse(localStorage.getItem(storageKey) || "null");
    if (saved && ["bottom", "rail", "expanded"].includes(saved.variant)) {
      tweaks.variant = saved.variant;
      for (const key of ["keyboard", "cutout", "dark", "large"]) {
        if (typeof saved[key] === "boolean") tweaks[key] = saved[key];
      }
      for (const key of ["width", "height"]) {
        if (Number.isFinite(saved[key]) && saved[key] >= 280 && saved[key] <= 1600) tweaks[key] = saved[key];
      }
    }
  } catch (error) {
    // Some file:// or privacy configurations disable storage. The model remains session-local.
    console.warn("Preview preferences are session-local:", error.name);
  }

  const pages = [
    { id: "home", label: "首页", icon: "home" },
    { id: "search", label: "搜索", icon: "search" },
    { id: "library", label: "音乐库", icon: "library" },
    { id: "settings", label: "设置", icon: "settings" },
  ];
  const kinds = ["歌曲", "专辑", "作者", "歌单"];
  const providers = ["演示音源", "名称很长的演示音源 / Long Provider Name"];
  const state = { page: "search", kind: "歌曲", provider: providers[0], query: "夜航", playing: false, player: false, singleLyrics: false, current: 0 };
  let resultTracks = sampleTracks(state.query);
  let queueTracks = resultTracks.slice();
  let focusBeforeOverlay = null;
  let feedbackTimer = 0;

  function node(tag, className, content) {
    const result = document.createElement(tag);
    if (className) result.className = className;
    if (content !== undefined) result.textContent = content;
    return result;
  }
  function icon(name) {
    const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    svg.setAttribute("class", "icon");
    svg.setAttribute("aria-hidden", "true");
    const use = document.createElementNS("http://www.w3.org/2000/svg", "use");
    use.setAttribute("href", `#i-${name}`);
    svg.append(use);
    return svg;
  }
  function button(label, className, callback) {
    const result = node("button", className, label);
    result.type = "button";
    if (callback) result.addEventListener("click", callback);
    return result;
  }
  function sampleTracks(query) {
    return Array.from({ length: 30 }, (_, index) => ({
      id: `${query}:${state.kind}:${index}`,
      title: `${query || "音乐"} · 排版样本 ${String(index + 1).padStart(2, "0")}`,
      artist: index % 6 === 4 ? "很长的作者名称 / A long artist name · 演示专辑" : "演示作者 · 封面占位",
      duration: index % 2 ? "04:08" : "03:32",
    }));
  }
  function navButton(page) {
    const item = button("", "nav-item", () => switchPage(page.id));
    item.dataset.page = page.id;
    item.append(icon(page.icon), node("span", "", page.label));
    item.setAttribute("aria-label", page.label);
    return item;
  }
  for (const page of pages) {
    $("#rail-nav").append(navButton(page));
    $("#bottom-nav").append(navButton(page));
  }
  function switchPage(id) {
    if (!pages.some(page => page.id === id)) return;
    state.page = id;
    state.player = false;
    frame.dataset.page = id;
    for (const page of $$(".app-page")) page.hidden = page.dataset.page !== id;
    for (const item of $$(".nav-item")) {
      if (item.dataset.page === id) item.setAttribute("aria-current", "page");
      else item.removeAttribute("aria-current");
    }
    applyLayout();
  }
  for (const kind of kinds) {
    const item = button(kind, "", () => selectKind(kind));
    item.dataset.kind = kind;
    $("#kind-tabs").append(item);
  }
  function selectKind(kind) {
    state.kind = kind;
    for (const item of $$("#kind-tabs button")) item.setAttribute("aria-pressed", String(item.dataset.kind === kind));
    if (state.query) renderResults();
  }
  function trackRow(track, index, source, showMore = true) {
    const row = node("div", "track-row");
    row.dataset.trackId = track.id;
    const target = button("", "track-select", () => {
      queueTracks = source.slice();
      state.current = index;
      state.playing = true;
      updatePlayer();
      feedback("已切换演示曲目；不输出音频");
    });
    target.setAttribute("aria-label", `选择演示曲目：${track.title}`);
    target.append(node("span", "track-number", String(index + 1).padStart(2, "0")), node("span", "track-cover", "封面"));
    const copy = node("span", "track-text");
    copy.append(node("strong", "", track.title), node("small", "", track.artist));
    target.append(copy);
    row.append(target, node("span", "track-duration", track.duration));
    if (showMore) {
      const more = button("", "icon-button", () => showTrackMenu(track));
      more.setAttribute("aria-label", `${track.title} 的更多操作`);
      more.append(icon("more"));
      row.append(more);
    }
    return row;
  }
  function renderResults() {
    resultTracks = sampleTracks(state.query);
    const fragment = document.createDocumentFragment();
    resultTracks.forEach((track, index) => fragment.append(trackRow(track, index, resultTracks)));
    $("#track-list").replaceChildren(fragment);
    $("#results-label").textContent = `“${state.query}” · ${state.kind} · 30 个排版样本`;
    $("#search-results").hidden = false;
    $("#search-discovery").hidden = true;
    updatePlayer();
  }
  function submitSearch(query) {
    const clean = query.trim().slice(0, 200);
    if (!clean) return;
    state.query = clean;
    $("#query").value = clean;
    renderResults();
    $("#search-scroll").scrollTop = 0;
    $("#query").blur();
    setTweak("keyboard", false);
  }
  $("#search-form").addEventListener("submit", event => {
    event.preventDefault();
    submitSearch($("#query").value);
  });
  $("#clear-query").addEventListener("click", () => {
    state.query = "";
    $("#query").value = "";
    $("#search-results").hidden = true;
    $("#search-discovery").hidden = false;
    $("#search-scroll").scrollTop = 0;
    $("#query").focus();
  });
  for (let index = 1; index <= 20; index++) {
    const label = index === 4 ? "A long history query / 长搜索词排版演示" : `历史关键词 ${String(index).padStart(2, "0")}`;
    $("#history-chips").append(button(label, "", () => submitSearch(label)));
  }
  for (const [container, count] of [["#home-grid", 8], ["#library-grid", 6]]) {
    for (let index = 1; index <= count; index++) {
      const card = button("", "cover-card", () => showQueue("歌单排版预览"));
      card.append(node("span", "cover-placeholder", "封面占位"), node("strong", "", `歌单排版样本 ${String(index).padStart(2, "0")}`), node("small", "", "演示内容 · 非真实推荐"));
      $(container).append(card);
    }
  }

  function updatePlayer() {
    const track = queueTracks[state.current];
    $("#mini-player").hidden = !track;
    $("#mini-title").textContent = $("#player-title").textContent = track?.title || "尚未选择演示曲目";
    for (const toggle of $$(".play-toggle")) {
      toggle.setAttribute("aria-label", state.playing ? "暂停演示状态" : "播放演示状态");
      toggle.setAttribute("aria-pressed", String(state.playing));
      toggle.disabled = !track;
      toggle.replaceChildren(icon(state.playing ? "pause" : "play"));
    }
    for (const row of $$(".track-row")) row.classList.toggle("selected", row.dataset.trackId === track?.id);
  }
  for (const toggle of $$(".play-toggle")) toggle.addEventListener("click", () => { state.playing = !state.playing; updatePlayer(); });
  function nextTrack(delta) {
    if (!queueTracks.length) return;
    state.current = (state.current + delta + queueTracks.length) % queueTracks.length;
    updatePlayer();
  }
  $("#seek").addEventListener("input", event => {
    const seconds = Math.round(212 * Number(event.target.value) / 100);
    $("#elapsed").textContent = `${String(Math.floor(seconds / 60)).padStart(2, "0")}:${String(seconds % 60).padStart(2, "0")}`;
    $(".mini-progress").style.width = `${event.target.value}%`;
  });
  $("#player-page-toggle").addEventListener("click", () => {
    state.singleLyrics = !state.singleLyrics;
    applyLayout();
  });
  $("#translation-toggle").addEventListener("change", event => {
    for (const translation of $$(".translation")) translation.hidden = !event.target.checked;
  });

  function showOverlay(title, content, actions = []) {
    if (overlay.hidden) focusBeforeOverlay = document.activeElement;
    $("#overlay-title").textContent = title;
    $("#overlay-body").replaceChildren(content);
    $("#overlay-footer").replaceChildren(...actions.map(action => button(action.label, action.primary ? "primary-button" : "text-button", action.run)));
    $("#overlay-footer").hidden = actions.length === 0;
    overlay.hidden = false;
    safe.inert = true;
    $("#mock-keyboard").inert = true;
    $("#overlay-close").focus({ preventScroll: true });
  }
  function closeOverlay() {
    overlay.hidden = true;
    safe.inert = false;
    $("#mock-keyboard").inert = false;
    if (focusBeforeOverlay?.isConnected && focusBeforeOverlay.getClientRects().length) focusBeforeOverlay.focus({ preventScroll: true });
    else $("#query").focus({ preventScroll: true });
  }
  $("#overlay-close").addEventListener("click", closeOverlay);
  $(".overlay-backdrop").addEventListener("click", closeOverlay);
  document.addEventListener("keydown", event => {
    if (!overlay.hidden) {
      if (event.key === "Escape") { event.preventDefault(); closeOverlay(); }
      if (event.key === "Tab") {
        const items = $$("button, input, textarea, select, [tabindex='0']", $(".overlay-panel")).filter(item => !item.disabled && item.getClientRects().length);
        const first = items[0], last = items.at(-1);
        if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last.focus(); }
        else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first.focus(); }
      }
    } else if (event.key === "Escape" && state.player) {
      state.player = false;
      applyLayout();
    }
  });
  function option(label, selected, callback) {
    const result = button("", "overlay-option", callback);
    result.append(node("span", "", label));
    result.setAttribute("aria-pressed", String(selected));
    if (selected) result.append(icon("check"));
    return result;
  }
  function showFilters() {
    const content = node("div");
    content.append(node("h3", "", "搜索类型"));
    for (const kind of kinds) content.append(option(kind, state.kind === kind, () => { selectKind(kind); closeOverlay(); }));
    content.append(node("h3", "", "音源（预览占位）"));
    for (const provider of providers) content.append(option(provider, state.provider === provider, () => {
      state.provider = provider;
      $("#provider-label").textContent = provider;
      closeOverlay();
    }));
    showOverlay("搜索筛选", content);
  }
  function showQueue(title = "播放队列") {
    const content = node("div");
    content.append(node("p", "empty-note", "演示队列：可选择曲目并滚动至末项；真实播放与拖排在 Flutter 阶段验收。"));
    queueTracks.forEach((track, index) => content.append(trackRow(track, index, queueTracks, false)));
    if (!queueTracks.length) content.append(node("p", "empty-note", "队列为空。回到搜索选择演示曲目可恢复播放条。"));
    showOverlay(title, content, [
      { label: "清空", run: () => showOverlay("清空演示队列？", node("p", "empty-note", "只清空本页演示状态，不影响任何应用数据。"), [
        { label: "取消", run: () => showQueue() },
        { label: "清空", primary: true, run: () => { queueTracks = []; state.current = 0; state.playing = false; updatePlayer(); closeOverlay(); } },
      ]) },
      { label: "完成", primary: true, run: closeOverlay },
    ]);
    updatePlayer();
  }
  function showTrackMenu(track) {
    const content = node("div");
    content.append(node("p", "empty-note", track.title));
    content.append(option("查看演示队列", false, () => showQueue()));
    content.append(option("音质选择（布局示意）", false, () => {
      const choices = node("div");
      for (const quality of ["标准", "高品质", "无损", "Hi-Res"]) choices.append(option(quality, quality === "无损", () => { closeOverlay(); feedback(`音质选项：${quality}（仅演示）`); }));
      showOverlay("音质选择", choices);
    }));
    showOverlay("曲目操作", content);
  }
  function showForm(kind) {
    const configurations = {
      path: ["下载路径", "目录", "Music / BakaMusic", "系统目录选择器在 Flutter/设备阶段接入。此处检查短高表单布局。"],
      naming: ["文件命名", "命名模板", "{artist} - {title}", "输入后旋转预览，草稿保持。保存仅展示反馈。"],
      import: ["导入插件", "插件地址", "https://example.invalid/plugin.js", "仅演示输入和键盘避让，不请求此地址、不执行插件。"],
    };
    const [title, label, value, note] = configurations[kind];
    const form = node("div", "overlay-form");
    const caption = node("label", "", label);
    caption.htmlFor = "demo-form-input";
    const input = node("input");
    input.id = "demo-form-input";
    input.value = value;
    form.append(caption, input, node("p", "", note));
    showOverlay(title, form, [
      { label: "取消", run: closeOverlay },
      { label: "保存示意", primary: true, run: () => { closeOverlay(); feedback("表单确认可达；未写入应用设置"); } },
    ]);
  }
  function feedback(message) {
    clearTimeout(feedbackTimer);
    $("#feedback").textContent = message;
    $("#feedback").hidden = false;
    feedbackTimer = setTimeout(() => { $("#feedback").hidden = true; }, 2200);
  }
  document.addEventListener("click", event => {
    const target = event.target.closest("[data-action]");
    if (!target) return;
    switch (target.dataset.action) {
      case "filters": showFilters(); break;
      case "queue": showQueue(); break;
      case "player": state.player = true; tweaks.keyboard = false; applyLayout(); break;
      case "close-player": state.player = false; applyLayout(); break;
      case "next": nextTrack(1); break;
      case "previous": nextTrack(-1); break;
      case "path": case "naming": case "import": showForm(target.dataset.action); break;
      case "downloads": showOverlay("下载管理", node("p", "empty-note", "布局约定：短工具栏 + 可滚动任务列表；批量操作只保留一层。本预览不创建下载任务。")); break;
      case "navigation": {
        const content = node("nav");
        for (const page of pages) content.append(option(page.label, state.page === page.id, () => { switchPage(page.id); closeOverlay(); }));
        showOverlay("页面导航", content);
        break;
      }
    }
  });

  function persist() {
    try { localStorage.setItem(storageKey, JSON.stringify(tweaks)); }
    catch (error) { console.warn("Preview preferences remain session-local:", error.name); }
    if (window.parent !== window) window.parent.postMessage({ type: "__edit_mode_set_keys", edits: tweaks }, "*");
  }
  function setTweak(key, value) { tweaks[key] = value; applyLayout(); persist(); }
  for (const [key, selector] of [["keyboard", "#ime-toggle"], ["cutout", "#cutout-toggle"], ["dark", "#dark-toggle"], ["large", "#large-toggle"], ["dark", "#setting-dark"], ["large", "#setting-large"]]) {
    $(selector).addEventListener("change", event => setTweak(key, event.target.checked));
  }
  $("#dismiss-ime").addEventListener("click", () => setTweak("keyboard", false));
  $("#preset").addEventListener("change", event => {
    [tweaks.width, tweaks.height] = event.target.value.split(",").map(Number);
    applyLayout(); persist();
  });
  $("#rotate").addEventListener("click", () => {
    [tweaks.width, tweaks.height] = [tweaks.height, tweaks.width];
    applyLayout(); persist();
  });
  for (const choice of $$(".direction")) choice.addEventListener("click", () => {
    tweaks.variant = choice.dataset.variant;
    [tweaks.width, tweaks.height] = tweaks.variant === "expanded" ? [1280, 800] : [844, 390];
    tweaks.keyboard = false;
    applyLayout(); persist();
  });
  function showTweaks(visible) {
    $("#tweaks").hidden = !visible;
    $("#tweaks-toggle").setAttribute("aria-expanded", String(visible));
  }
  $("#tweaks-toggle").addEventListener("click", () => showTweaks($("#tweaks").hidden));
  window.addEventListener("message", event => {
    if (event.source !== window.parent) return;
    if (event.data?.type === "__activate_edit_mode") showTweaks(true);
    if (event.data?.type === "__deactivate_edit_mode") showTweaks(false);
  });
  if (window.parent !== window) window.parent.postMessage({ type: "__edit_mode_available" }, "*");

  function applyLayout() {
    frame.style.setProperty("--frame-width", `${tweaks.width}px`);
    frame.style.setProperty("--frame-height", `${tweaks.height}px`);
    const rawWidth = frame.clientWidth;
    const rawHeight = frame.clientHeight;
    const horizontalInsets = tweaks.cutout && rawWidth > rawHeight ? 44 : 0;
    const safeTop = tweaks.cutout && rawWidth <= rawHeight ? 32 : 0;
    const safeBottom = tweaks.cutout ? 21 : 0;
    const W = Math.max(0, rawWidth - horizontalInsets * 2);
    const H = Math.max(0, rawHeight - safeTop - safeBottom);
    const keyboard = tweaks.keyboard ? Math.max(0, Math.min(rawHeight < 480 ? 180 : 260, rawHeight - 100)) : 0;
    const V = Math.max(0, rawHeight - safeTop - Math.max(safeBottom, keyboard));
    const focus = keyboard > 0 && (H < 480 || V < 280);
    let mode = W >= 1200 && H >= 600 ? "expanded" : W >= 600 || (W >= 520 && H < 480) ? "rail" : W < 520 && H < 480 ? "menu" : "bottom";
    if (tweaks.variant === "bottom" && W >= 520) mode = "bottom"; // Explicit comparison, not a production preference.
    const navWidth = focus || state.player ? 0 : mode === "expanded" ? 240 : mode === "rail" ? 80 : 0;
    const contentWidth = W - navWidth;
    frame.style.setProperty("--nav-width", `${navWidth}px`);
    frame.style.setProperty("--safe-l", `${horizontalInsets}px`);
    frame.style.setProperty("--safe-r", `${horizontalInsets}px`);
    frame.style.setProperty("--safe-t", `${safeTop}px`);
    frame.style.setProperty("--safe-b", `${Math.max(0, safeBottom - keyboard)}px`);
    frame.style.setProperty("--ime", `${keyboard}px`);
    frame.style.setProperty("--art-size", `${Math.max(48, Math.min(280, V - 244 * (tweaks.large ? 1.16 : 1)))}px`);
    frame.style.setProperty("--transport-height", tweaks.large ? "185px" : "162px");
    frame.dataset.nav = mode;
    frame.dataset.focus = String(focus);
    frame.dataset.player = String(state.player);
    for (const key of ["dark", "large", "cutout"]) frame.classList.toggle(key, tweaks[key]);
    frame.classList.toggle("short", H < 360);
    frame.classList.toggle("very-short", V < 220);
    frame.classList.toggle("ime-active", keyboard > 0);
    frame.classList.toggle("narrow", contentWidth < 480);
    frame.classList.toggle("wide-content", contentWidth >= 800);
    frame.classList.toggle("player-single", W < 600);
    frame.classList.toggle("show-single-lyrics", state.singleLyrics);
    $("#mock-keyboard").hidden = keyboard === 0;
    for (const [key, selector] of [["keyboard", "#ime-toggle"], ["cutout", "#cutout-toggle"], ["dark", "#dark-toggle"], ["large", "#large-toggle"], ["dark", "#setting-dark"], ["large", "#setting-large"]]) $(selector).checked = tweaks[key];
    for (const choice of $$(".direction")) {
      const active = choice.dataset.variant === tweaks.variant;
      choice.classList.toggle("selected", active);
      choice.setAttribute("aria-pressed", String(active));
    }
    const labels = { menu: "紧凑导航菜单", rail: "80 dp 紧凑侧栏", expanded: "240 dp 展开侧栏", bottom: "底部导航" };
    $("#layout-label").textContent = state.player ? "全屏播放器 · 独立布局" : focus ? "输入专注 · 导航与播放条暂收起" : labels[mode];
    $("#metrics-label").textContent = `实际窗口 ${rawWidth} × ${rawHeight} · 安全内容 ${W} × ${Math.round(V)}`;
    $("#mode-note").textContent = tweaks.cutout ? `示意安全区：左右 ${horizontalInsets} / 顶 ${safeTop} / 底 ${safeBottom}` : "原比例排版；不是缩小的截图";
    $("#setting-nav").textContent = labels[mode];
    const preset = `${tweaks.width},${tweaks.height}`;
    const existing = $$("#preset option").some(option => option.id !== "custom-preset" && option.value === preset);
    $("#custom-preset")?.remove();
    if (!existing) {
      const option = node("option", "", `${tweaks.width} × ${tweaks.height} · 旋转窗口`);
      option.id = "custom-preset"; option.value = preset; $("#preset").append(option);
    }
    $("#preset").value = preset;
  }

  selectKind(state.kind);
  switchPage(state.page);
  new ResizeObserver(applyLayout).observe(frame);
  window.addEventListener("resize", applyLayout);
})();
