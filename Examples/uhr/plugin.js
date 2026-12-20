let settings = padly.settings;
let endsAt = 0;
let playing = false;

const pad = (value) => String(value).padStart(2, "0");

function clockText() {
  const now = new Date();
  let hours = now.getHours();
  let suffix = "";
  if (settings.format === "12") {
    suffix = hours < 12 ? " AM" : " PM";
    hours = hours % 12 || 12;
  }
  const seconds = settings.seconds ? `:${pad(now.getSeconds())}` : "";
  return `${pad(hours)}:${pad(now.getMinutes())}${seconds}${suffix}`;
}

function update() {
  padly.setState("clock", { title: clockText() });
  if (!endsAt) {
    padly.setState("timer", { title: settings.label, symbol: "play.fill" });
    return;
  }
  const left = Math.max(0, Math.round((endsAt - Date.now()) / 1000));
  padly.setState("timer", { title: `${Math.floor(left / 60)}:${pad(left % 60)}`, symbol: "stop.fill" });
  if (left === 0) {
    endsAt = 0;
    padly.host.notify(settings.label, "Die Zeit ist um.").catch((error) => padly.log(error.message));
    update();
  }
}

padly.register({
  onStart() {
    padly.every(500, update);
    update();
  },
  onSettings(next) {
    settings = next;
    update();
  },
  actions: {
    async clock() {
      await padly.host.notify("Uhrzeit", clockText());
      return { ok: true };
    },
    timer(params) {
      endsAt = endsAt ? 0 : Date.now() + (params.minutes || settings.defaultMinutes) * 60000;
      update();
      return { ok: true };
    },
    async playpause() {
      await padly.host.media("playPause");
      playing = !playing;
      padly.setState("playpause", { symbol: playing ? "stop.fill" : "play.fill" });
      return { ok: true };
    },
  },
});
