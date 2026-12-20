"use strict";

const element = (id) => document.getElementById(id);
const views = ["loading", "pairing", "deck"];

let token = localStorage.getItem("padly.token");
let socket = null;
let state = null;
let pageID = localStorage.getItem("padly.page");
let retry = 500;
let lastPong = 0;
let toastTimer = 0;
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
    for (const id of pending.values()) mark(id, "failed");
    pending.clear();
    if (!token) return;
    setLink(false);
    if (!state) element("loading-text").textContent = "Der Mac ist nicht erreichbar. Neuer Versuch …";
    setTimeout(connect, retry);
    retry = Math.min(retry * 2, 5000);
  };
}

function receive(message) {
  lastPong = Date.now();
  if (message.type === "state") {
    state = message;
    retry = 500;
    setLink(true);
    show("deck");
    render();
  } else if (message.type === "live") {
    applyLive(message.buttons);
  } else if (message.type === "result") {
    pending.delete(message.requestID);
    mark(message.buttonID, message.ok ? "done" : "failed");
    if (message.ok) flash(message.buttonID);
    if (!message.ok) toast(message.message || "Die Aktion ist fehlgeschlagen.");
  } else if (message.type === "unauthorized") {
    forget("Dieses Gerät ist nicht mehr gekoppelt.");
  }
}

function forget(reason) {
  token = null;
  state = null;
  localStorage.removeItem("padly.token");
  element("pair-error").textContent = reason;
  show("pairing");
  if (socket) socket.close();
}

function setLink(online) {
  const link = element("link");
  link.classList.toggle("offline", !online);
  link.setAttribute("aria-label", online ? "Verbunden" : "Keine Verbindung zum Mac");
}

function mark(buttonID, kind) {
  if (kind === "done") feedback.delete(buttonID);
  else feedback.set(buttonID, kind);
  decorate(buttonID);
  if (kind === "failed") {
    setTimeout(() => {
      if (feedback.get(buttonID) === kind) {
        feedback.delete(buttonID);
        decorate(buttonID);
      }
    }, 1200);
  }
}

function buttonFor(buttonID) {
  const id = String(buttonID).toLowerCase();
  for (const page of state?.pages || []) {
    const found = page.buttons.find((entry) => entry.id.toLowerCase() === id);
    if (found) return found;
  }
  return null;
}

const flashes = new Map();

function flash(buttonID) {
  const button = buttonFor(buttonID);
  const key = keyFor(button?.id ?? buttonID);
  if (!button?.status || !key) return;
  const note = key.querySelector(".status");
  note.textContent = button.status;
  key.classList.remove("done");
  void key.offsetWidth;
  key.classList.add("done");
  clearTimeout(flashes.get(button.id));
  flashes.set(button.id, setTimeout(() => key.classList.remove("done"), 1400));
}

function keyFor(buttonID) {
  return element("grid").querySelector(`[data-id="${CSS.escape(buttonID)}"]`);
}

function decorate(buttonID) {
  const key = keyFor(buttonID);
  if (!key) return;
  const kind = feedback.get(buttonID);
  key.classList.toggle("failed", kind === "failed");
  key.classList.toggle("busy", kind === "busy");
  const note = key.querySelector(".mark");
  note.textContent = kind === "failed" ? "✕" : key.classList.contains("blocked") ? "!" : "";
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

function arrangement(page) {
  return { columns: page.columns, rows: page.rows };
}

function render() {
  if (!state) return;
  const page = currentPage();
  pageID = page.id;
  element("deck").classList.toggle("bare", state.showTabs === false);

  element("tabs").replaceChildren(...state.pages.map((entry) => {
    const tab = document.createElement("button");
    tab.type = "button";
    tab.role = "tab";
    tab.textContent = entry.name;
    tab.setAttribute("aria-selected", String(entry.id === page.id));
    tab.onclick = () => selectPage(entry.id);
    return tab;
  }));
  element("tabs").querySelector('[aria-selected="true"]')?.scrollIntoView({ inline: "nearest", block: "nearest" });
  element("dots").hidden = state.pages.length < 2;
  element("dots").replaceChildren(...state.pages.map((entry) => {
    const dot = document.createElement("span");
    if (entry.id === page.id) dot.className = "on";
    return dot;
  }));

  let { columns, rows } = arrangement(page);
  let slots = Array.from({ length: columns * rows }, (_, slot) => slot);
  if (page.fill && page.buttons.length > 0) {
    const used = new Set(page.buttons.map((entry) => entry.slot));
    const usedRows = [...new Set([...used].map((slot) => Math.floor(slot / columns)))].sort((a, b) => a - b);
    const usedColumns = [...new Set([...used].map((slot) => slot % columns))].sort((a, b) => a - b);
    slots = usedRows.flatMap((row) => usedColumns.map((column) => row * columns + column));
    columns = usedColumns.length;
    rows = usedRows.length;
  }
  const cells = slots.map((slot) => {
    const button = page.buttons.find((entry) => entry.slot === slot);
    if (button) return keyElement(button);
    const blank = document.createElement("div");
    blank.className = "blank";
    return blank;
  });
  const grid = element("grid");
  grid.replaceChildren(...cells);
  const shape = { columns, rows };
  for (const id of feedback.keys()) decorate(id);
  element("empty").hidden = page.buttons.length > 0;
  grid.hidden = page.buttons.length === 0;
  layout(shape);
}

let shape = { columns: 4, rows: 3 };

function layout(next) {
  if (next) shape = next;
  const board = element("board");
  const style = getComputedStyle(board);
  const rect = board.getBoundingClientRect();
  const width = rect.width - parseFloat(style.paddingLeft) - parseFloat(style.paddingRight);
  const height = rect.height - parseFloat(style.paddingTop) - parseFloat(style.paddingBottom);
  if (width <= 0 || height <= 0) return;
  const unit = Math.min(width / shape.columns, height / shape.rows);
  const gap = Math.round(Math.min(Math.max(unit * 0.09, 6), 18));
  const pad = Math.round(Math.min(Math.max(unit * 0.1, 8), 20));
  const roomWidth = Math.floor(Math.max(44, (width - pad * 2 - gap * (shape.columns - 1)) / shape.columns));
  const roomHeight = Math.floor(Math.max(44, (height - pad * 2 - gap * (shape.rows - 1)) / shape.rows));
  const keyWidth = Math.min(roomWidth, Math.round(roomHeight * 1.2));
  const keyHeight = Math.min(roomHeight, Math.round(roomWidth * 1.2));
  const chassis = element("chassis").style;
  chassis.setProperty("--kw", `${keyWidth}px`);
  chassis.setProperty("--kh", `${keyHeight}px`);
  chassis.setProperty("--key", `${Math.min(keyWidth, keyHeight)}px`);
  chassis.setProperty("--gap", `${gap}px`);
  chassis.setProperty("--pad", `${pad}px`);
  chassis.setProperty("--columns", String(shape.columns));
}

new ResizeObserver(() => layout()).observe(element("board"));
addEventListener("orientationchange", () => setTimeout(() => layout(), 250));
visualViewport?.addEventListener("resize", () => layout());

function mask(symbol) {
  return `url("/icons/${encodeURIComponent(symbol)}.svg")`;
}

function applyLive(buttons) {
  if (!state) return;
  const known = new Map(Object.entries(buttons).map(([id, value]) => [id.toLowerCase(), value]));
  for (const page of state.pages) {
    for (const button of page.buttons) {
      const next = known.get(button.id.toLowerCase());
      if (!next) continue;
      const rich = next.cover !== button.cover || Boolean(next.subtitle) !== Boolean(button.subtitle) || Boolean(next.progress) !== Boolean(button.progress);
      Object.assign(button, { title: next.title, symbol: next.symbol, subtitle: next.subtitle, cover: next.cover, progress: next.progress });
      if (button.progress) button.progress.at = performance.now();
      const key = keyFor(button.id);
      if (!key) continue;
      if (rich) {
        key.replaceWith(keyElement(button));
        decorate(button.id);
        continue;
      }
      const label = key.querySelector(".label");
      label.textContent = next.title;
      label.hidden = !next.title;
      const subtitle = key.querySelector(".subtitle");
      if (subtitle) subtitle.textContent = next.subtitle || "";
      key.querySelector(".icon")?.style.setProperty("--mask", mask(next.symbol));
      key.setAttribute("aria-label", describe(button));
    }
  }
}

function describe(button) {
  const text = [button.title, button.subtitle].filter(Boolean).join(", ") || "Taste ohne Titel";
  return button.hint ? `${text}. ${button.hint}` : text;
}

function tick() {
  if (!state) return;
  const now = performance.now();
  for (const page of state.pages) {
    for (const button of page.buttons) {
      const progress = button.progress;
      if (!progress) continue;
      const fill = keyFor(button.id)?.querySelector(".progress > span");
      if (!fill) continue;
      const elapsed = progress.playing ? (now - progress.at) / 1000 : 0;
      const share = Math.min(1, (progress.position + elapsed) / progress.duration);
      fill.style.transform = `scaleX(${share})`;
    }
  }
}

setInterval(tick, 250);

function keyElement(button) {
  const key = document.createElement("button");
  key.type = "button";
  key.className = button.hint ? "key blocked" : "key";
  key.dataset.id = button.id;
  key.setAttribute("aria-label", describe(button));

  const face = document.createElement("span");
  face.className = "face";
  face.style.setProperty("--color", button.color);
  face.style.setProperty("--text", button.textColor);
  if (!button.title) face.classList.add("untitled");
  if (button.cover) {
    face.classList.add("cover");
    const art = document.createElement("img");
    art.className = "art";
    art.src = button.cover;
    art.alt = "";
    art.draggable = false;
    face.append(art);
  } else if (button.image) {
    face.classList.add("picture");
    const image = document.createElement("img");
    image.src = button.image;
    image.alt = "";
    image.draggable = false;
    face.append(image);
  } else {
    const icon = document.createElement("span");
    icon.className = "icon";
    icon.style.setProperty("--mask", mask(button.symbol));
    face.append(icon);
  }
  const label = document.createElement("span");
  label.className = "label";
  label.textContent = button.title;
  label.hidden = !button.title;
  const note = document.createElement("span");
  note.className = "mark";
  note.textContent = button.hint ? "!" : "";
  note.hidden = !button.hint;
  const status = document.createElement("span");
  status.className = "status";
  status.setAttribute("aria-live", "polite");
  face.append(label);
  if (button.subtitle) {
    const subtitle = document.createElement("span");
    subtitle.className = "subtitle";
    subtitle.textContent = button.subtitle;
    face.append(subtitle);
    face.classList.add("titled");
  }
  if (button.progress) {
    if (button.progress.at === undefined) button.progress.at = performance.now();
    const track = document.createElement("span");
    track.className = "progress";
    const fill = document.createElement("span");
    track.append(fill);
    face.append(track);
  }
  face.append(note, status);
  key.append(face);
  key.onpointerdown = () => key.classList.add("down");
  key.onpointerup = key.onpointerleave = key.onpointercancel = () => key.classList.remove("down");
  key.onclick = () => press(button);
  return key;
}

let audio = null;

function vary(value, amount) {
  return value * (1 + (Math.random() * 2 - 1) * amount);
}

function strike(context, output, time, { modes, burst, level }) {
  const length = Math.ceil(context.sampleRate * (burst * 8 + 0.002));
  const buffer = context.createBuffer(1, length, context.sampleRate);
  const samples = buffer.getChannelData(0);
  for (let index = 0; index < length; index += 1) {
    samples[index] = (Math.random() * 2 - 1) * Math.exp(-index / (context.sampleRate * burst));
  }
  const source = context.createBufferSource();
  source.buffer = buffer;
  for (const [frequency, quality, amount] of modes) {
    const mode = context.createBiquadFilter();
    mode.type = "bandpass";
    mode.frequency.value = vary(frequency, 0.04);
    mode.Q.value = quality;
    const gain = context.createGain();
    gain.gain.value = vary(amount * level, 0.15);
    source.connect(mode).connect(gain).connect(output);
  }
  source.start(time);
}

const voices = {
  click: (context, output, time) => {
    strike(context, output, time, { burst: 0.0007, level: 6.39, modes: [[3300, 18, 1], [5200, 22, 0.7], [7600, 25, 0.45], [2100, 10, 0.4]] });
    strike(context, output, time + vary(0.012, 0.15), { burst: 0.0012, level: 4.26, modes: [[1200, 6, 0.8], [2400, 8, 0.5], [480, 4, 0.5]] });
  },
  tick: (context, output, time) => {
    strike(context, output, time, { burst: 0.0008, level: 2.76, modes: [[2600, 5, 1], [4100, 7, 0.6], [1500, 3, 0.4]] });
    strike(context, output, time + vary(0.006, 0.2), { burst: 0.001, level: 1.38, modes: [[900, 4, 0.5], [2000, 5, 0.3]] });
  },
  pop: (context, output, time) => {
    strike(context, output, time, { burst: 0.002, level: 8.19, modes: [[170, 4, 1], [380, 5, 0.8], [820, 6, 0.5], [1600, 6, 0.25]] });
    strike(context, output, time + vary(0.004, 0.2), { burst: 0.0006, level: 2.34, modes: [[2400, 8, 0.4], [3600, 10, 0.2]] });
  },
  clack: (context, output, time) => {
    strike(context, output, time, { burst: 0.0006, level: 5.7, modes: [[1900, 12, 1], [3100, 14, 0.8], [4700, 16, 0.6], [900, 5, 0.5]] });
    strike(context, output, time + vary(0.004, 0.2), { burst: 0.0015, level: 2.85, modes: [[600, 3, 0.6], [1400, 5, 0.4]] });
  },
  glass: (context, output, time) => {
    strike(context, output, time, { burst: 0.0005, level: 6.5, modes: [[3800, 25, 1], [6100, 30, 0.7], [2600, 15, 0.5]] });
    strike(context, output, time + vary(0.045, 0.1), { burst: 0.0005, level: 4.55, modes: [[3700, 25, 1], [5900, 30, 0.6], [2500, 15, 0.5]] });
  },
};

function tap() {
  try { navigator.vibrate?.(12); } catch {}
  const sound = state?.sound;
  const voice = sound && voices[sound.name];
  if (!voice) return;
  try {
    audio ??= new (window.AudioContext || window.webkitAudioContext)();
    if (audio.state !== "running") audio.resume();
    const output = audio.createGain();
    output.gain.value = Math.min(Math.max(sound.volume, 0), 1);
    output.connect(audio.destination);
    voice(audio, output, audio.currentTime + 0.005);
  } catch {}
}

function go(target) {
  if (!state || state.pages.length === 0) return false;
  const index = state.pages.findIndex((page) => page.id === pageID);
  const count = state.pages.length;
  let next;
  if (target === "next") next = state.pages[Math.min(index + 1, count - 1)];
  else if (target === "previous") next = state.pages[Math.max(index - 1, 0)];
  else next = state.pages.find((page) => page.id.toLowerCase() === target.toLowerCase());
  if (!next || next.id === pageID) return false;
  selectPage(next.id);
  return true;
}

function press(button) {
  if (button.hint) {
    toast(button.hint);
    return;
  }
  if (feedback.get(button.id) === "busy") return;
  if (button.page) {
    if (go(button.page)) tap();
    return;
  }
  tap();
  const requestID = `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
  if (send({ type: "press", buttonID: button.id, requestID })) {
    pending.set(requestID, button.id);
    mark(button.id, "busy");
  }
}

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

element("deck").addEventListener("pointerup", () => {
  const root = document.documentElement;
  if (matchMedia("(pointer: coarse)").matches && !document.fullscreenElement && root.requestFullscreen) {
    root.requestFullscreen().catch(() => {});
  }
});

let swipe = null;
element("board").addEventListener("touchstart", (event) => {
  swipe = event.touches.length !== 1 ? null : { x: event.touches[0].clientX, y: event.touches[0].clientY };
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

element("code").addEventListener("input", (event) => {
  const field = event.target;
  field.value = field.value.replace(/\D/g, "").slice(0, 6);
  if (field.value.length === 6) element("device").focus();
});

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

if (token) {
  show("loading");
  connect();
} else {
  show("pairing");
}
