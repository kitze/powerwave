import { appendFileSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = dirname(fileURLToPath(import.meta.url));
const LOG_DIR = join(ROOT, "logs");
mkdirSync(LOG_DIR, { recursive: true });
const log = (...parts) => {
  try {
    appendFileSync(join(LOG_DIR, "plugin.log"), `${new Date().toISOString()} ${parts.map(String).join(" ")}\n`);
  } catch {}
};

function arg(name) {
  const i = process.argv.indexOf(name);
  return i >= 0 ? process.argv[i + 1] : undefined;
}

const sdPort = arg("-port");
const pluginUUID = arg("-pluginUUID") || "com.kitze.voxcore";
const registerEvent = arg("-registerEvent") || "registerPlugin";
if (!sdPort) process.exit(2);

const VOXCORE_WS_URL = process.env.VOXCORE_WS_URL || "ws://127.0.0.1:48955";
const BUSES = ["monitor", "stream", "micFX"];
const BUS_LABELS = { monitor: "MON", stream: "STR", micFX: "MFX" };

let sdWs = null;
let voxWs = null;
let voxState = null;

// Active Stream Deck / Freedeck contexts: context -> { action, settings, busIndex }
const contexts = new Map();

function esc(str = "") {
  return String(str).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
}

function svgURI(svg) {
  return `data:image/svg+xml;base64,${Buffer.from(svg).toString("base64")}`;
}

function sendSD(event, context, payload = {}) {
  if (!sdWs || sdWs.readyState !== WebSocket.OPEN) return;
  sdWs.send(JSON.stringify({ event, context, payload }));
}

function sendVox(actionObj) {
  if (voxWs && voxWs.readyState === WebSocket.OPEN) {
    voxWs.send(JSON.stringify(actionObj));
  } else {
    // Fallback HTTP POST in case WS is reconnecting
    fetch("http://127.0.0.1:48955/api/action", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(actionObj)
    })
      .then((r) => r.json())
      .then((res) => {
        if (res?.state) {
          voxState = res.state;
          renderAll();
        }
      })
      .catch(() => {});
  }
}

function keySVG({ badge, main, sub, accent = "#38BDF8", bg = "#0C1018", active = false }) {
  const border = active ? accent : "#232B3D";
  return svgURI(
    `<svg xmlns="http://www.w3.org/2000/svg" width="144" height="144" viewBox="0 0 144 144">` +
      `<rect width="144" height="144" rx="24" fill="${bg}"/>` +
      `<rect x="3" y="3" width="138" height="138" rx="22" fill="none" stroke="${border}" stroke-width="3"/>` +
      `<rect x="16" y="14" width="112" height="22" rx="7" fill="${accent}" opacity="0.18"/>` +
      `<text x="72" y="29" text-anchor="middle" fill="${accent}" font-family="-apple-system,SF Mono,Menlo" font-size="12" font-weight="800">${esc(badge)}</text>` +
      `<text x="72" y="84" text-anchor="middle" fill="#F4F7FC" font-family="-apple-system,Helvetica" font-size="24" font-weight="800">${esc(main)}</text>` +
      `<text x="72" y="120" text-anchor="middle" fill="#98A2B8" font-family="-apple-system,SF Mono,Menlo" font-size="12" font-weight="700">${esc(sub)}</text>` +
      `</svg>`
  );
}

function stripSVG({ title, value, subtitle = "", pct = 0, accent = "#38BDF8", muted = false }) {
  const color = muted ? "#F87171" : accent;
  const clamped = Math.max(0, Math.min(1, pct));
  const barW = Math.round(176 * clamped);
  return svgURI(
    `<svg xmlns="http://www.w3.org/2000/svg" width="200" height="100" viewBox="0 0 200 100">` +
      `<rect width="200" height="100" fill="#0A0D14"/>` +
      `<text x="12" y="24" fill="#98A2B8" font-family="-apple-system,Helvetica" font-size="13" font-weight="700">${esc(title.slice(0, 18))}</text>` +
      `<text x="188" y="24" text-anchor="end" fill="${color}" font-family="SF Mono,Menlo" font-size="13" font-weight="800">${esc(subtitle)}</text>` +
      `<text x="12" y="58" fill="#F4F7FC" font-family="SF Mono,Menlo" font-size="24" font-weight="800">${esc(value)}</text>` +
      `<rect x="12" y="74" width="176" height="12" rx="6" fill="#1B2130"/>` +
      `<rect x="12" y="74" width="${barW}" height="12" rx="6" fill="${color}"/>` +
      `</svg>`
  );
}

function findChannel(settings) {
  const list = voxState?.channels || [];
  if (!list.length) return null;
  const target = settings?.channelId || settings?.channel;
  if (target) {
    const m = list.find((c) => c.id === target || c.name.toLowerCase() === String(target).toLowerCase());
    if (m) return m;
  }
  return list[0];
}

function renderContext(context) {
  const info = contexts.get(context);
  if (!info) return;
  const { action, settings } = info;

  if (!voxState) {
    if (action.includes("dial")) {
      sendSD("setFeedback", context, {
        "full-canvas": stripSVG({ title: "VOXCORE", value: "OFFLINE", subtitle: "48955", pct: 0, accent: "#64748B" })
      });
    } else {
      sendSD("setImage", context, {
        image: keySVG({ badge: "VOXCORE", main: "WAIT", sub: "APP OFF", accent: "#64748B" }),
        target: 0
      });
    }
    return;
  }

  const ch = findChannel(settings);
  if (!ch) return;

  if (action === "com.kitze.voxcore.mic-mute") {
    const muted = Boolean(ch.mutedMicFX);
    sendSD("setImage", context, {
      image: keySVG({
        badge: ch.name.toUpperCase().slice(0, 11),
        main: muted ? "MUTED" : "LIVE",
        sub: muted ? "MIC OFF" : "ON AIR",
        accent: muted ? "#F87171" : "#34D399",
        bg: muted ? "#240D12" : "#0A1713",
        active: true
      }),
      target: 0
    });
  } else if (action === "com.kitze.voxcore.channel-dial") {
    const bus = settings?.bus || BUSES[info.busIndex % BUSES.length];
    const vol = bus === "monitor" ? ch.monitorVolume : bus === "stream" ? ch.streamVolume : ch.micFXVolume;
    const muted = bus === "monitor" ? ch.mutedMonitor : bus === "stream" ? ch.mutedStream : ch.mutedMicFX;
    const pct = Math.max(0, Math.min(1, vol / 1.5));
    const display = muted ? "MUTED" : `${Math.round(vol * 100)}%`;
    sendSD("setFeedback", context, {
      "full-canvas": stripSVG({
        title: ch.name,
        value: display,
        subtitle: BUS_LABELS[bus] || bus.toUpperCase(),
        pct: muted ? 0 : pct,
        accent: bus === "monitor" ? "#38BDF8" : bus === "stream" ? "#A78BFA" : "#34D399",
        muted
      })
    });
  } else if (action === "com.kitze.voxcore.gain-dial") {
    const gain = Number(ch.inputGainDb || 0);
    const bypassed = Boolean(ch.dspBypassed);
    const pct = (gain + 12) / 36;
    sendSD("setFeedback", context, {
      "full-canvas": stripSVG({
        title: "SM7B TRIM",
        value: `${gain >= 0 ? "+" : ""}${gain.toFixed(1)} dB`,
        subtitle: bypassed ? "BYPASS" : "DSP ON",
        pct,
        accent: bypassed ? "#F87171" : "#38BDF8",
        muted: bypassed
      })
    });
  } else if (action === "com.kitze.voxcore.voice-isolation") {
    const on = Boolean(ch.voiceIsolationEnabled);
    const pct = Number(ch.voiceIsolationStrength || 0);
    if (info.isEncoder) {
      sendSD("setFeedback", context, {
        "full-canvas": stripSVG({
          title: "VOICE ISO (ANE)",
          value: on ? `${Math.round(pct * 100)}%` : "OFF",
          subtitle: on ? "NEURAL" : "BYPASS",
          pct: on ? pct : 0,
          accent: "#A78BFA",
          muted: !on
        })
      });
    } else {
      sendSD("setImage", context, {
        image: keySVG({
          badge: "ANE ISOLATE",
          main: on ? `${Math.round(pct * 100)}%` : "OFF",
          sub: on ? "ACTIVE" : "BYPASSED",
          accent: on ? "#A78BFA" : "#64748B",
          bg: on ? "#161126" : "#0C1018",
          active: on
        }),
        target: 0
      });
    }
  } else if (action === "com.kitze.voxcore.preset") {
    const name = String(voxState.activePreset || "SM7B");
    const short = name.replace(/^SM7B\s+/i, "").slice(0, 10);
    sendSD("setImage", context, {
      image: keySVG({
        badge: "SM7B PRESET",
        main: short.toUpperCase(),
        sub: `${Number(voxState.latencyMs || 0).toFixed(1)}ms`,
        accent: "#38BDF8",
        active: true
      }),
      target: 0
    });
  } else if (action === "com.kitze.voxcore.dsp-bypass") {
    const bypassed = Boolean(ch.dspBypassed);
    sendSD("setImage", context, {
      image: keySVG({
        badge: "STUDIO DSP",
        main: bypassed ? "RAW" : "ACTIVE",
        sub: bypassed ? "BYPASSED" : "SM7B FX",
        accent: bypassed ? "#FBBF24" : "#34D399",
        active: !bypassed
      }),
      target: 0
    });
  } else if (action === "com.kitze.voxcore.monitor-output") {
    const outName = String(voxState.monitorOutputName || "Default").slice(0, 12);
    sendSD("setImage", context, {
      image: keySVG({
        badge: "MONITOR OUT",
        main: outName.split(" ")[0].toUpperCase().slice(0, 8),
        sub: outName,
        accent: "#38BDF8",
        active: true
      }),
      target: 0
    });
  }
}

function renderAll() {
  for (const ctx of contexts.keys()) renderContext(ctx);
}

function connectVoxCore() {
  try {
    voxWs = new WebSocket(VOXCORE_WS_URL);
    voxWs.addEventListener("open", () => {
      log("Connected to VoxCore control server");
    });
    voxWs.addEventListener("message", (ev) => {
      try {
        const msg = JSON.parse(String(ev.data));
        if (msg.event === "state" && msg.data) {
          voxState = msg.data;
          renderAll();
        } else if (msg.event === "reply" && msg.data?.state) {
          voxState = msg.data.state;
          renderAll();
        }
      } catch {}
    });
    voxWs.addEventListener("close", () => {
      voxState = null;
      renderAll();
      setTimeout(connectVoxCore, 2000);
    });
    voxWs.addEventListener("error", () => {});
  } catch {
    setTimeout(connectVoxCore, 2000);
  }
}

function connectStreamDeck() {
  sdWs = new WebSocket(`ws://127.0.0.1:${sdPort}`);
  sdWs.addEventListener("open", () => {
    sdWs.send(JSON.stringify({ event: registerEvent, uuid: pluginUUID }));
    log(`Registered ${pluginUUID} on port ${sdPort}`);
  });

  sdWs.addEventListener("message", (ev) => {
    let msg;
    try { msg = JSON.parse(String(ev.data)); } catch { return; }
    const { event, action, context, payload = {} } = msg;

    if (event === "willAppear") {
      contexts.set(context, {
        action,
        settings: payload.settings || {},
        isEncoder: payload.controller === "Encoder",
        busIndex: 0
      });
      renderContext(context);
      return;
    }
    if (event === "willDisappear") {
      contexts.delete(context);
      return;
    }
    if (event === "didReceiveSettings") {
      const prev = contexts.get(context);
      if (prev) {
        prev.settings = payload.settings || {};
        renderContext(context);
      }
      return;
    }

    const info = contexts.get(context) || { action, settings: payload.settings || {}, busIndex: 0 };
    const ch = findChannel(info.settings);
    const channelId = ch?.id || "mic-1";

    if (event === "keyDown") {
      if (action === "com.kitze.voxcore.mic-mute") {
        sendVox({ action: "toggle_mute", channelId, bus: "all" });
      } else if (action === "com.kitze.voxcore.voice-isolation") {
        sendVox({ action: "toggle_voice_isolation", channelId });
      } else if (action === "com.kitze.voxcore.preset") {
        sendVox({ action: "apply_preset", channelId, preset: info.settings?.preset || "next" });
      } else if (action === "com.kitze.voxcore.dsp-bypass") {
        sendVox({ action: "toggle_dsp_bypass", channelId });
      } else if (action === "com.kitze.voxcore.monitor-output") {
        sendVox({ action: "cycle_monitor_output" });
      }
    } else if (event === "dialRotate") {
      const ticks = Number(payload.ticks || 0);
      if (action === "com.kitze.voxcore.channel-dial") {
        const bus = info.settings?.bus || BUSES[info.busIndex % BUSES.length];
        sendVox({ action: "set_volume", channelId, bus, delta: ticks * 0.05 });
      } else if (action === "com.kitze.voxcore.gain-dial") {
        sendVox({ action: "set_input_gain", channelId, deltaDb: ticks * 1.0 });
      } else if (action === "com.kitze.voxcore.voice-isolation") {
        sendVox({ action: "set_voice_isolation_strength", channelId, delta: ticks * 0.05 });
      }
    } else if (event === "dialDown") {
      if (action === "com.kitze.voxcore.channel-dial") {
        const bus = info.settings?.bus || BUSES[info.busIndex % BUSES.length];
        sendVox({ action: "toggle_mute", channelId, bus });
      } else if (action === "com.kitze.voxcore.gain-dial") {
        sendVox({ action: "toggle_dsp_bypass", channelId });
      } else if (action === "com.kitze.voxcore.voice-isolation") {
        sendVox({ action: "toggle_voice_isolation", channelId });
      }
    } else if (event === "touchTap") {
      if (action === "com.kitze.voxcore.channel-dial") {
        info.busIndex = (info.busIndex + 1) % BUSES.length;
        renderContext(context);
      } else if (action === "com.kitze.voxcore.gain-dial") {
        sendVox({ action: "apply_preset", channelId, preset: "next" });
      }
    }
  });
}

connectVoxCore();
connectStreamDeck();
