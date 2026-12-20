"use strict";

const element = (id) => document.getElementById(id);
const views = ["loading", "pairing", "deck"];

let token = localStorage.getItem("padly.token");
let socket = null;
let state = null;
let pageID = localStorage.getItem("padly.page");
let editing = false;
let online = false;
let retry = 500;
let lastPong = 0;
let toastTimer = 0;
let selected = null;
let selectedColor = null;
let drag = null;
const pending = new Map();
const feedback = new Map();

function show(view) {
  for (const id of views) element(id).hidden = id !== view;
}

function toast(message) {
  const box = element("toast");
  box.textContent = message;
  box.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { box.hidden = true; }, 4000);
}

function setStatus(connected) {
  online = connected;
  const status = element("status");
  status.textContent = connected ? "Verbunden" : "Getrennt";
  status.className = connected ? "online" : "offline";
}

function send(message) {
  if (!socket || socket.readyState !== WebSocket.OPEN) {
    toast("Keine Verbindung zum Mac.");
    return false;
  }
  socket.send(JSON.stringify(message));
  return true;
}

function connect() {
  if (!token || socket) return;
  const current = new WebSocket(`ws://${location.host}/ws`);
  socket = current;
  current.onopen = () => {
    lastPong = Date.now();
    current.send(JSON.stringify({ type: "auth", token }));
  };
  current.onmessage = (event) => receive(JSON.parse(event.data));
  current.onclose = () => {
    if (socket !== current) return;
    socket = null;
    setStatus(false);
    for (const id of pending.values()) mark(id, "failed");
    pending.clear();
    if (!token) return;
    if (!state) element("loading").firstElementChild.textContent = "Der Mac ist nicht erreichbar. Neuer Versuch …";
    setTimeout(connect, retry);
    retry = Math.min(retry * 2, 5000);
  };
}

function receive(message) {
  lastPong = Date.now();
  if (message.type === "state") {
    state = message;
    retry = 500;
    setStatus(true);
    if (!drag) render();
    show("deck");
  } else if (message.type === "live") {
    applyLive(message.buttons);
  } else if (message.type === "saved") {
    element("settings").close();
  } else if (message.type === "result") {
    pending.delete(message.requestID);
    mark(message.buttonID, message.ok ? "done" : "failed");
    if (!message.ok) toast(message.message || "Die Aktion ist fehlgeschlagen.");
  } else if (message.type === "notice") {
    toast(message.message);
  } else if (message.type === "unauthorized") {
    forget("Dieses Gerät ist nicht mehr gekoppelt.");
  }
}

function forget(reason) {
  token = null;
  state = null;
  localStorage.removeItem("padly.token");
  if (element("sheet").open) element("sheet").close();
  if (element("settings").open) element("settings").close();
  element("pair-error").textContent = reason;
  show("pairing");
  if (socket) socket.close();
}

function mark(buttonID, kind) {
  feedback.set(buttonID, kind);
  decorate(buttonID);
  if (kind !== "busy") {
    setTimeout(() => {
      if (feedback.get(buttonID) === kind) {
        feedback.delete(buttonID);
        decorate(buttonID);
      }
    }, 1200);
  }
}

function decorate(buttonID) {
  const key = element("grid").querySelector(`[data-id="${CSS.escape(buttonID)}"]`);
  if (!key) return;
  const kind = feedback.get(buttonID);
  for (const name of ["busy", "done", "failed"]) key.classList.toggle(name, kind === name);
  const symbols = { busy: "…", done: "✓ Erledigt", failed: "✕ Fehler" };
  const note = key.querySelector(".mark");
  note.textContent = symbols[kind] || (key.classList.contains("blocked") ? "! Gesperrt" : "");
  note.hidden = note.textContent === "";
}

function currentPage() {
  return state.pages.find((page) => page.id === pageID) || state.pages[0];
}

function selectPage(id) {
  pageID = id;
  localStorage.setItem("padly.page", id);
  render();
}

function render() {
  const page = currentPage();
  pageID = page.id;
  if (state.editingLocked) editing = false;

  const edit = element("edit");
  edit.disabled = state.editingLocked;
  edit.textContent = state.editingLocked ? "Gesperrt" : editing ? "Fertig" : "Bearbeiten";
  edit.setAttribute("aria-pressed", String(editing));

  element("plugins").hidden = !editing || state.plugins.length === 0;

  element("tabs").replaceChildren(...state.pages.map((entry) => {
    const tab = document.createElement("button");
    tab.type = "button";
    tab.role = "tab";
    tab.textContent = entry.name;
    tab.setAttribute("aria-selected", String(entry.id === page.id));
    tab.onclick = () => selectPage(entry.id);
    return tab;
  }));

  const cells = [];
  for (let slot = 0; slot < page.columns * page.rows; slot += 1) {
    const button = page.buttons.find((entry) => entry.slot === slot);
    cells.push(button ? keyElement(button, slot) : slotElement(page, slot));
  }
  const grid = element("grid");
  grid.classList.toggle("editing", editing);
  grid.style.gridTemplateColumns = `repeat(${page.columns}, var(--side))`;
  grid.replaceChildren(...cells);
  for (const id of feedback.keys()) decorate(id);
  element("empty").hidden = page.buttons.length > 0 || editing;
  grid.hidden = page.buttons.length === 0 && !editing;
  layout();
}

function layout() {
  if (!state) return;
  const page = currentPage();
  const board = element("board");
  const style = getComputedStyle(board);
  const width = board.clientWidth - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
  const height = board.clientHeight - parseFloat(style.paddingTop) - parseFloat(style.paddingBottom);
  const gap = 8;
  const byWidth = (width - gap * (page.columns - 1)) / page.columns;
  const byHeight = (height - gap * (page.rows - 1)) / page.rows;
  const side = Math.max(44, Math.floor(Math.min(byWidth, Math.max(byHeight, 56), 180)));
  element("grid").style.setProperty("--side", `${side}px`);
}

function keyElement(button, slot) {
  const key = document.createElement("button");
  key.type = "button";
  key.className = button.hint ? "key blocked" : "key";
  key.dataset.id = button.id;
  key.dataset.slot = slot;
  key.style.setProperty("--color", colorHex(button.color));
  key.setAttribute("aria-label", button.hint ? `${button.title}. ${button.hint}` : button.title || "Taste ohne Titel");

  if (button.image) {
    const image = document.createElement("img");
    image.src = button.image;
    image.alt = "";
    key.append(image);
  } else {
    const icon = document.createElement("span");
    icon.className = "icon";
    icon.style.setProperty("--mask", mask(button.symbol));
    key.append(icon);
  }
  const label = document.createElement("span");
  label.className = "label";
  label.textContent = button.title;
  const note = document.createElement("span");
  note.className = "mark";
  note.textContent = button.hint ? "! Gesperrt" : "";
  note.hidden = !button.hint;
  key.append(label, note);

  if (editing) {
    key.onpointerdown = (event) => startDrag(event, button, key);
    key.onclick = (event) => { if (event.detail === 0) openSheet(button); };
  } else {
    key.onclick = () => press(button);
  }
  return key;
}

function colorHex(id) {
  return state.colors.find((color) => color.id === id)?.hex;
}

function mask(symbol) {
  return `url("/symbols/${encodeURIComponent(symbol)}.png")`;
}

function applyLive(buttons) {
  if (!state) return;
  const known = new Map(Object.entries(buttons).map(([id, value]) => [id.toLowerCase(), value]));
  for (const page of state.pages) {
    for (const button of page.buttons) {
      const next = known.get(button.id.toLowerCase());
      if (!next) continue;
      button.title = next.title;
      button.symbol = next.symbol;
      const key = element("grid").querySelector(`[data-id="${CSS.escape(button.id)}"]`);
      if (!key) continue;
      key.querySelector(".label").textContent = next.title;
      key.querySelector(".icon")?.style.setProperty("--mask", mask(next.symbol));
      key.setAttribute("aria-label", button.hint ? `${next.title}. ${button.hint}` : next.title);
    }
  }
}

function renderFields() {
  const plugin = state.plugins.find((entry) => entry.id === element("plugin-select").value);
  if (!plugin) return;
  element("fields").replaceChildren(...plugin.fields.flatMap((field) => {
    const label = document.createElement("label");
    label.textContent = field.title;
    const value = plugin.values[field.key];
    const input = document.createElement(field.type === "choice" ? "select" : "input");
    input.id = `field-${field.key}`;
    input.dataset.key = field.key;
    input.dataset.type = field.type;
    if (field.type === "toggle") {
      input.type = "checkbox";
      input.checked = value === true;
      label.className = "toggle";
      label.append(input);
      return [label];
    }
    if (field.type === "choice") {
      input.replaceChildren(...field.options.map((option) => new Option(option.title, option.value)));
    } else if (field.type === "number") {
      input.type = "number";
      input.step = "any";
      if (field.min !== undefined) input.min = field.min;
      if (field.max !== undefined) input.max = field.max;
    }
    input.value = value;
    label.htmlFor = input.id;
    return [label, input];
  }));
}

element("plugins").onclick = () => {
  element("plugin-select").replaceChildren(...state.plugins.map((plugin) => new Option(plugin.name, plugin.id)));
  renderFields();
  element("settings").showModal();
};
element("plugin-select").onchange = renderFields;
element("settings-cancel").onclick = () => element("settings").close();
element("settings-form").onsubmit = (event) => {
  event.preventDefault();
  const values = {};
  for (const input of element("fields").querySelectorAll("[data-key]")) {
    if (input.dataset.type === "toggle") values[input.dataset.key] = input.checked;
    else if (input.dataset.type === "number") values[input.dataset.key] = Number(input.value);
    else values[input.dataset.key] = input.value;
  }
  send({ type: "edit", op: "pluginSettings", pluginID: element("plugin-select").value, values });
};

function slotElement(page, slot) {
  if (!editing) {
    const spacer = document.createElement("div");
    spacer.className = "slot";
    return spacer;
  }
  const add = document.createElement("button");
  add.type = "button";
  add.className = "slot";
  add.dataset.slot = slot;
  add.textContent = "+";
  add.setAttribute("aria-label", `Taste auf Platz ${slot + 1} anlegen`);
  add.onclick = () => send({ type: "edit", op: "add", pageID: page.id, slot });
  return add;
}

function press(button) {
  if (button.hint) {
    toast(button.hint);
    return;
  }
  if (feedback.get(button.id) === "busy") return;
  const requestID = `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
  if (send({ type: "press", buttonID: button.id, requestID })) {
    pending.set(requestID, button.id);
    mark(button.id, "busy");
    if (navigator.vibrate) navigator.vibrate(15);
  }
}

function startDrag(event, button, key) {
  event.preventDefault();
  drag = { button, key, x: event.clientX, y: event.clientY, moved: false };
  key.setPointerCapture(event.pointerId);
  key.onpointermove = (move) => {
    if (drag && Math.hypot(move.clientX - drag.x, move.clientY - drag.y) > 10) {
      drag.moved = true;
      key.classList.add("dragging");
    }
  };
  key.onpointerup = (up) => {
    const finished = drag;
    drag = null;
    key.classList.remove("dragging");
    if (!finished) return;
    if (!finished.moved) {
      openSheet(button);
      return;
    }
    const target = document.elementsFromPoint(up.clientX, up.clientY)
      .map((node) => node.closest("[data-slot]"))
      .find((node) => node && node !== key);
    if (target) send({ type: "edit", op: "move", buttonID: button.id, slot: Number(target.dataset.slot) });
    else render();
  };
  key.onpointercancel = () => {
    drag = null;
    render();
  };
}

function openSheet(button) {
  selected = button.id;
  selectedColor = button.color;
  element("title").value = button.title;
  const names = state.symbols.includes(button.symbol) ? state.symbols : [...state.symbols, button.symbol];
  element("symbol").replaceChildren(...names.map((name) => new Option(name, name)));
  element("symbol").value = button.symbol;
  element("delete").textContent = "Löschen";
  renderSwatches();
  element("sheet").showModal();
}

function renderSwatches() {
  element("swatches").replaceChildren(...state.colors.map(({ id, title, hex }) => {
    const swatch = document.createElement("button");
    swatch.type = "button";
    swatch.role = "radio";
    swatch.style.setProperty("--color", hex);
    swatch.setAttribute("aria-checked", String(id === selectedColor));
    swatch.setAttribute("aria-label", title);
    swatch.onclick = () => {
      selectedColor = id;
      renderSwatches();
    };
    return swatch;
  }));
}

function closeSheetWith(message) {
  if (send(message)) element("sheet").close();
}

element("sheet-form").onsubmit = (event) => {
  event.preventDefault();
  closeSheetWith({
    type: "edit",
    op: "update",
    buttonID: selected,
    title: element("title").value.slice(0, 40),
    symbol: element("symbol").value,
    color: selectedColor,
  });
};

element("cancel").onclick = () => element("sheet").close();
element("duplicate").onclick = () => closeSheetWith({ type: "edit", op: "duplicate", buttonID: selected });
element("delete").onclick = () => {
  const button = element("delete");
  if (button.textContent === "Löschen") {
    button.textContent = "Wirklich löschen";
    return;
  }
  closeSheetWith({ type: "edit", op: "delete", buttonID: selected });
};

element("edit").onclick = () => {
  editing = !editing;
  render();
};

element("pair-form").onsubmit = async (event) => {
  event.preventDefault();
  const error = element("pair-error");
  const code = element("code").value.replace(/\D/g, "");
  if (code.length !== 6) {
    error.textContent = "Der Code hat sechs Ziffern.";
    return;
  }
  const button = element("pair-button");
  button.disabled = true;
  button.textContent = "Koppelt …";
  error.textContent = "";
  try {
    const response = await fetch("/api/pair", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ code, name: element("device").value || defaultName() }),
    });
    const reply = await response.json();
    if (response.ok && reply.token) {
      token = reply.token;
      localStorage.setItem("padly.token", token);
      element("code").value = "";
      show("loading");
      connect();
    } else {
      error.textContent = reply.message || "Die Kopplung ist fehlgeschlagen.";
    }
  } catch {
    error.textContent = "Der Mac ist nicht erreichbar.";
  } finally {
    button.disabled = false;
    button.textContent = "Koppeln";
  }
};

function defaultName() {
  const agent = navigator.userAgent;
  if (/iPad/.test(agent) || (/Macintosh/.test(agent) && navigator.maxTouchPoints > 1)) return "iPad";
  if (/iPhone/.test(agent)) return "iPhone";
  if (/Android/.test(agent)) return "Android-Gerät";
  if (/Macintosh/.test(agent)) return "Mac";
  if (/Windows/.test(agent)) return "Windows-PC";
  return "Browser";
}

let swipe = null;
element("board").addEventListener("touchstart", (event) => {
  swipe = editing || event.touches.length !== 1 ? null : { x: event.touches[0].clientX, y: event.touches[0].clientY };
}, { passive: true });
element("board").addEventListener("touchend", (event) => {
  if (!swipe || !state) return;
  const dx = event.changedTouches[0].clientX - swipe.x;
  const dy = event.changedTouches[0].clientY - swipe.y;
  swipe = null;
  if (Math.abs(dx) < 60 || Math.abs(dx) < Math.abs(dy) * 1.5) return;
  event.preventDefault();
  const index = state.pages.findIndex((page) => page.id === pageID) + (dx < 0 ? 1 : -1);
  if (state.pages[index]) selectPage(state.pages[index].id);
});

new ResizeObserver(layout).observe(element("board"));

setInterval(() => {
  if (!socket || socket.readyState !== WebSocket.OPEN) return;
  if (Date.now() - lastPong > 25000) socket.close();
  else socket.send(JSON.stringify({ type: "ping" }));
}, 10000);

document.addEventListener("visibilitychange", () => {
  if (document.visibilityState !== "visible" || !token) return;
  if (socket && socket.readyState === WebSocket.OPEN) socket.send(JSON.stringify({ type: "ping" }));
  else connect();
});

setStatus(false);
if (token) {
  show("loading");
  connect();
} else {
  show("pairing");
}
