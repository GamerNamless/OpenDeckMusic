/// Generates the transparent self-contained OBS Browser Source overlay HTML/CSS/JS
/// for `integration:streamer_overlay`.
String buildStreamerOverlayHtml() {
  return r'''<!DOCTYPE html>
<html lang="ru">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>OpenDeck Music — Streamer Alert Overlay</title>
<style>
  :root {
    --accent: #8B5CF6;
    --accent2: #06B6D4;
    --bg: rgba(15, 17, 26, 0.86);
    --border: rgba(255, 255, 255, 0.14);
    --text: #F8FAFC;
    --muted: #94A3B8;
  }
  * { box-sizing: border-box; margin: 0; padding: 0; }
  html, body {
    width: 100%;
    height: 100%;
    background: transparent !important;
    overflow: hidden;
    font-family: "Segoe UI", Inter, -apple-system, BlinkMacSystemFont, Roboto, sans-serif;
    color: var(--text);
  }
  .stage {
    position: fixed;
    inset: 0;
    padding: 24px;
    display: flex;
    pointer-events: none;
  }
  .stage.pos-bottom-left { align-items: flex-end; justify-content: flex-start; }
  .stage.pos-bottom-right { align-items: flex-end; justify-content: flex-end; }
  .stage.pos-top-left { align-items: flex-start; justify-content: flex-start; }
  .stage.pos-top-right { align-items: flex-start; justify-content: flex-end; }

  .card {
    position: relative;
    display: flex;
    align-items: center;
    gap: 14px;
    min-width: 320px;
    max-width: 470px;
    padding: 12px 16px 14px 12px;
    border-radius: 18px;
    background: var(--bg);
    border: 1px solid var(--border);
    backdrop-filter: blur(18px);
    -webkit-backdrop-filter: blur(18px);
    box-shadow: 0 18px 42px rgba(0,0,0,0.48), 0 0 28px color-mix(in srgb, var(--accent) 24%, transparent);
    overflow: hidden;
    opacity: 0;
    transform: translateY(22px) scale(0.95);
    transition: opacity 420ms cubic-bezier(0.22, 1, 0.36, 1),
                transform 460ms cubic-bezier(0.22, 1, 0.36, 1);
  }
  .card.visible {
    opacity: 1;
    transform: translateY(0) scale(1);
  }

  /* Theme variants */
  .card.theme-minimal_pill {
    border-radius: 999px;
    padding: 8px 20px 8px 8px;
    background: rgba(14, 15, 20, 0.92);
    box-shadow: 0 12px 30px rgba(0,0,0,0.45);
  }
  .card.theme-minimal_pill .cover-wrap {
    width: 52px; height: 52px; border-radius: 999px;
  }
  .card.theme-cyber_card {
    border-radius: 10px;
    background: linear-gradient(135deg, rgba(16, 14, 30, 0.94), rgba(20, 26, 46, 0.9));
    border: 1.5px solid var(--accent);
    box-shadow: 0 0 24px color-mix(in srgb, var(--accent) 45%, transparent), inset 0 0 16px color-mix(in srgb, var(--accent) 16%, transparent);
  }
  .card.theme-broadcast_bar {
    border-radius: 12px;
    border-left: 5px solid var(--accent);
    background: rgba(12, 14, 20, 0.92);
    min-width: 380px;
  }

  .glow {
    position: absolute;
    width: 170px;
    height: 170px;
    top: -60px;
    left: -40px;
    border-radius: 50%;
    background: radial-gradient(circle, color-mix(in srgb, var(--accent) 36%, transparent), transparent 70%);
    pointer-events: none;
  }

  .cover-wrap {
    position: relative;
    flex-shrink: 0;
    width: 64px;
    height: 64px;
    border-radius: 13px;
    overflow: hidden;
    background: #1B1F30;
    border: 1px solid rgba(255,255,255,0.12);
    box-shadow: 0 8px 20px rgba(0,0,0,0.36);
  }
  .cover-wrap.hidden { display: none; }
  .cover-wrap img {
    width: 100%;
    height: 100%;
    object-fit: cover;
    display: block;
  }
  .cover-fallback {
    width: 100%;
    height: 100%;
    display: flex;
    align-items: center;
    justify-content: center;
  }

  .eq {
    position: absolute;
    right: 6px;
    bottom: 6px;
    display: flex;
    align-items: flex-end;
    gap: 2px;
    height: 14px;
    padding: 2px 4px;
    border-radius: 6px;
    background: rgba(10, 12, 18, 0.72);
  }
  .eq span {
    width: 2.5px;
    height: 4px;
    border-radius: 2px;
    background: var(--accent);
    animation: eqPulse 0.85s ease-in-out infinite alternate;
  }
  .eq span:nth-child(2) { animation-delay: 0.2s; background: var(--accent2); }
  .eq span:nth-child(3) { animation-delay: 0.4s; }
  .eq.paused span { animation: none; height: 3px; opacity: 0.5; }
  @keyframes eqPulse {
    0% { height: 3px; }
    100% { height: 11px; }
  }

  .meta {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 3px;
    z-index: 1;
  }
  .top-row {
    display: flex;
    align-items: center;
    gap: 6px;
  }
  .source-badge {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    font-size: 10px;
    font-weight: 700;
    letter-spacing: 0.4px;
    text-transform: uppercase;
    padding: 2px 7px;
    border-radius: 999px;
    background: color-mix(in srgb, var(--accent) 20%, transparent);
    color: var(--accent);
    border: 1px solid color-mix(in srgb, var(--accent) 42%, transparent);
  }
  .source-badge.hidden { display: none; }
  .now-label {
    font-size: 10px;
    font-weight: 600;
    color: var(--muted);
    letter-spacing: 0.5px;
    text-transform: uppercase;
  }
  .title {
    font-size: 16px;
    font-weight: 700;
    line-height: 1.22;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .artist {
    font-size: 13px;
    color: #CBD5E1;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }
  .tags {
    display: flex;
    flex-wrap: nowrap;
    gap: 5px;
    margin-top: 2px;
    overflow: hidden;
  }
  .tags.hidden { display: none; }
  .tag {
    font-size: 10px;
    font-weight: 600;
    color: var(--muted);
    background: rgba(255,255,255,0.07);
    padding: 1px 6px;
    border-radius: 6px;
    white-space: nowrap;
  }

  .progress-track {
    position: absolute;
    left: 0;
    right: 0;
    bottom: 0;
    height: 3px;
    background: rgba(255,255,255,0.08);
  }
  .progress-track.hidden { display: none; }
  .progress-fill {
    height: 100%;
    width: 0%;
    background: linear-gradient(90deg, var(--accent), var(--accent2));
    transition: width 260ms linear;
  }
</style>
</head>
<body>
<div id="stage" class="stage pos-bottom-left">
  <div id="card" class="card theme-glass_neon">
    <div class="glow"></div>
    <div id="coverWrap" class="cover-wrap">
      <img id="coverImg" alt="" style="display:none;" />
      <div id="coverFallback" class="cover-fallback">
        <svg viewBox="0 0 64 64" width="44" height="44" fill="none">
          <rect x="4" y="4" width="56" height="56" rx="13" fill="#12141D" stroke="#2A2F42" stroke-width="2"/>
          <rect x="11" y="11" width="19" height="19" rx="4.5" fill="#1E2233"/>
          <path d="M18 16L25 20.5L18 25V16Z" fill="#8B5CF6"/>
          <rect x="34" y="11" width="19" height="19" rx="4.5" fill="#1E2233"/>
          <rect x="38.5" y="17.5" width="2.6" height="6" rx="1.3" fill="#34D399"/>
          <rect x="42.5" y="14.5" width="2.6" height="12" rx="1.3" fill="#06B6D4"/>
          <rect x="46.5" y="16.5" width="2.6" height="8" rx="1.3" fill="#34D399"/>
          <rect x="11" y="34" width="19" height="19" rx="4.5" fill="#1E2233"/>
          <circle cx="20.5" cy="43.5" r="5.5" stroke="#38BDF8" stroke-width="1.8"/>
          <rect x="34" y="34" width="19" height="19" rx="4.5" fill="#1E2233"/>
          <line x1="38.5" y1="40" x2="48.5" y2="40" stroke="#F472B6" stroke-width="2.2" stroke-linecap="round"/>
          <line x1="38.5" y1="47" x2="46.5" y2="47" stroke="#A78BFA" stroke-width="2.2" stroke-linecap="round"/>
        </svg>
      </div>
      <div id="eq" class="eq paused"><span></span><span></span><span></span></div>
    </div>
    <div class="meta">
      <div class="top-row">
        <span id="sourceBadge" class="source-badge">OPENDECK</span>
        <span id="nowLabel" class="now-label">Сейчас играет</span>
      </div>
      <div id="title" class="title">Ожидание трека…</div>
      <div id="artist" class="artist">OpenDeck Music</div>
      <div id="tags" class="tags"></div>
    </div>
    <div id="progressTrack" class="progress-track">
      <div id="progressFill" class="progress-fill"></div>
    </div>
  </div>
</div>

<script>
  const stage = document.getElementById('stage');
  const card = document.getElementById('card');
  const coverWrap = document.getElementById('coverWrap');
  const coverImg = document.getElementById('coverImg');
  const coverFallback = document.getElementById('coverFallback');
  const eq = document.getElementById('eq');
  const sourceBadge = document.getElementById('sourceBadge');
  const nowLabel = document.getElementById('nowLabel');
  const titleEl = document.getElementById('title');
  const artistEl = document.getElementById('artist');
  const tagsEl = document.getElementById('tags');
  const progressTrack = document.getElementById('progressTrack');
  const progressFill = document.getElementById('progressFill');

  let hideTimer = null;
  let lastTriggerId = -1;
  let failedCoverUrl = null;
  let state = null;

  function sourceAccent(src, fallback) {
    switch (src) {
      case 'yandex': return '#FFD646';
      case 'spotify': return '#1ED760';
      case 'youtube': return '#FF4E45';
      case 'local': return '#38BDF8';
      default: return fallback || '#8B5CF6';
    }
  }

  function applyPayload(data) {
    state = data;
    const cfg = data.config || {};
    const track = data.track;

    const accent = cfg.accentHex || '#8B5CF6';
    document.documentElement.style.setProperty('--accent', accent);
    stage.className = 'stage pos-' + (cfg.position || 'bottom-left');
    card.className = 'card theme-' + (cfg.theme || 'glass_neon') + (card.classList.contains('visible') ? ' visible' : '');

    coverWrap.classList.toggle('hidden', cfg.showCover === false);
    sourceBadge.classList.toggle('hidden', cfg.showSourceIcon === false);
    tagsEl.classList.toggle('hidden', cfg.showTags === false);
    progressTrack.classList.toggle('hidden', cfg.showProgress === false);

    if (!track || !track.title) {
      card.classList.remove('visible');
      return;
    }

    titleEl.textContent = track.title;
    artistEl.textContent = track.album ? (track.artist + ' • ' + track.album) : track.artist;
    nowLabel.textContent = track.isPlaying ? 'Сейчас играет' : 'На паузе';
    eq.classList.toggle('paused', !track.isPlaying);

    const srcColor = sourceAccent(track.source, accent);
    sourceBadge.textContent = track.sourceLabel || track.source || 'OPENDECK';
    sourceBadge.style.color = srcColor;
    sourceBadge.style.borderColor = srcColor + '66';
    sourceBadge.style.background = srcColor + '22';

    if (track.coverUrl && track.coverUrl !== failedCoverUrl) {
      if (coverImg.src !== track.coverUrl) {
        failedCoverUrl = null;
        coverImg.src = track.coverUrl;
      }
      coverImg.style.display = 'block';
      coverFallback.style.display = 'none';
      coverImg.onerror = () => {
        failedCoverUrl = track.coverUrl;
        coverImg.style.display = 'none';
        coverFallback.style.display = 'flex';
      };
    } else {
      coverImg.style.display = 'none';
      coverFallback.style.display = 'flex';
    }

    tagsEl.innerHTML = '';
    const chips = [];
    if (track.bpm && track.bpm > 0) chips.push(Math.round(track.bpm) + ' BPM');
    if (track.year) chips.push(String(track.year));
    if (Array.isArray(track.tags)) {
      for (const t of track.tags.slice(0, 3)) chips.push('#' + t);
    }
    for (const c of chips) {
      const span = document.createElement('span');
      span.className = 'tag';
      span.textContent = c;
      tagsEl.appendChild(span);
    }

    const dur = track.durationMs || 0;
    const pos = track.positionMs || 0;
    const pct = dur > 0 ? Math.max(0, Math.min(100, (pos / dur) * 100)) : 0;
    progressFill.style.width = pct.toFixed(1) + '%';

    const autoHide = Number(cfg.autoHideSeconds || 0);
    const triggerId = Number(track.alertTriggerId || 0);
    if (autoHide <= 0) {
      clearTimeout(hideTimer);
      card.classList.add('visible');
    } else if (triggerId !== lastTriggerId) {
      lastTriggerId = triggerId;
      clearTimeout(hideTimer);
      card.classList.remove('visible');
      requestAnimationFrame(() => {
        requestAnimationFrame(() => card.classList.add('visible'));
      });
      hideTimer = setTimeout(() => card.classList.remove('visible'), autoHide * 1000);
    }
  }

  async function init() {
    try {
      const res = await fetch('/api/now-playing');
      if (res.ok) applyPayload(await res.json());
    } catch (_) {}

    const es = new EventSource('/events');
    es.onmessage = (ev) => {
      try { applyPayload(JSON.parse(ev.data)); } catch (_) {}
    };
  }
  init();
</script>
</body>
</html>''';
}
