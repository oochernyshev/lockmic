(() => {
  "use strict";

  /** Localized UI strings injected per page as window.LOCKMIC_I18N; English fallback. */
  const t = (key, fallback) => (window.LOCKMIC_I18N && window.LOCKMIC_I18N[key]) || fallback;

  /** GA4 (same property as the macOS app: G-0ZRQC93T49). No-op if gtag missing. */
  const track = (name, params) => {
    if (typeof gtag !== "function") return;
    gtag("event", name, Object.assign({ platform: "web", product: "lockmic_website" }, params || {}));
  };

  const linkLocation = (el) => {
    if (!el || !el.closest) return "page";
    if (el.closest(".nav-drawer")) return "drawer";
    if (el.closest(".nav-links") || el.closest(".nav-inner")) return "nav";
    if (el.closest(".hero")) return "hero";
    if (el.closest(".cta-band")) return "cta";
    if (el.closest(".footer")) return "footer";
    if (el.closest("#download") || el.closest(".download-card")) return "download";
    if (el.closest("#rate")) return "rate";
    if (el.closest("#faq")) return "faq";
    return "page";
  };

  // In-page section links (#features, #download, …)
  document.querySelectorAll('a[href^="#"]').forEach((a) => {
    a.addEventListener("click", () => {
      const href = a.getAttribute("href") || "";
      const sectionId = href.replace(/^#/, "") || "top";
      if (!sectionId || sectionId === "main") return; // skip “Skip to content”
      track("section_click", {
        section_id: sectionId,
        link_text: (a.textContent || "").trim().slice(0, 48),
        link_location: linkLocation(a),
      });
    });
  });

  const nav = document.getElementById("nav");
  const toggle = document.getElementById("navToggle");
  const drawer = document.getElementById("navDrawer");

  const onScroll = () => {
    if (!nav) return;
    nav.classList.toggle("scrolled", window.scrollY > 8);
  };
  onScroll();
  window.addEventListener("scroll", onScroll, { passive: true });

  if (toggle && drawer) {
    const setOpen = (open) => {
      toggle.setAttribute("aria-expanded", open ? "true" : "false");
      toggle.setAttribute("aria-label", open ? t("js.menu.close", "Close menu") : t("js.menu.open", "Open menu"));
      if (open) drawer.removeAttribute("hidden");
      else drawer.setAttribute("hidden", "");
    };
    toggle.addEventListener("click", () => {
      setOpen(toggle.getAttribute("aria-expanded") !== "true");
    });
    drawer.querySelectorAll("a").forEach((a) => {
      a.addEventListener("click", () => setOpen(false));
    });
  }

  const reveals = document.querySelectorAll(".reveal");
  if ("IntersectionObserver" in window) {
    const io = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (entry.isIntersecting) {
            entry.target.classList.add("visible");
            io.unobserve(entry.target);
          }
        });
      },
      { rootMargin: "0px 0px -8% 0px", threshold: 0.08 }
    );
    reveals.forEach((el, i) => {
      el.style.transitionDelay = `${Math.min(i % 6, 5) * 40}ms`;
      io.observe(el);
    });
  } else {
    reveals.forEach((el) => el.classList.add("visible"));
  }

  // Shared motion preference (hero film, odometers, etc.)
  const prefersReducedMotion =
    typeof matchMedia === "function" && matchMedia("(prefers-reduced-motion: reduce)").matches;

  // ── Scroll-scrubbed product film ────────────────────────────────────
  // The mic film is NOT a free-running loop. Scroll progress through
  // #scrollFilmTrack maps 0→1 onto video currentTime (live → muted).
  const heroVideo = document.getElementById("heroVideo");
  const heroAmbientVideo = document.getElementById("heroAmbientVideo");
  const heroMedia = document.getElementById("heroMedia");
  const scrollFilmTrack = document.getElementById("scrollFilmTrack");
  const scrollFilmBar = document.getElementById("scrollFilmBar");
  const scrollFilmStateLabel = document.getElementById("scrollFilmStateLabel");
  const scrollFilmDot = document.getElementById("scrollFilmDot");
  const scrollFilmHint = document.getElementById("scrollFilmHint");
  const scrollFilmCaption = document.getElementById("scrollFilmCaption");
  const scrollFilmState = document.getElementById("scrollFilmState");
  const heroFilms = [heroVideo, heroAmbientVideo].filter(Boolean);

  const armVideo = (video) => {
    if (!video) return;
    video.muted = true;
    video.defaultMuted = true;
    video.playsInline = true;
    video.loop = false;
    video.autoplay = false;
    video.removeAttribute("autoplay");
    video.removeAttribute("loop");
    video.setAttribute("muted", "");
    video.setAttribute("playsinline", "");
    video.setAttribute("webkit-playsinline", "");
    video.pause();
    try {
      video.volume = 0;
    } catch (_) {}
  };

  const clamp01 = (n) => Math.max(0, Math.min(1, n));

  /** Scroll progress through the sticky track (0 at pin start, 1 at pin end). */
  const scrollFilmProgress = () => {
    if (!scrollFilmTrack) return 0;
    const rect = scrollFilmTrack.getBoundingClientRect();
    const total = Math.max(1, scrollFilmTrack.offsetHeight - window.innerHeight);
    // When track top is at viewport top, progress ~0; when bottom hits viewport bottom, ~1
    return clamp01(-rect.top / total);
  };

  const stateForProgress = (p) => {
    if (p < 0.28) return { key: "live", label: t("js.film.live", "Live"), caption: t("js.film.live.caption", "Mic open · system hears you") };
    if (p < 0.62) return { key: "locking", label: t("js.film.locking", "Locking…"), caption: t("js.film.locking.caption", "Core Audio mute engaging") };
    return { key: "muted", label: t("js.film.muted", "Muted"), caption: t("js.film.muted.caption", "System-wide mute locked") };
  };

  let filmDuration = 0;
  let filmTargetTime = 0;
  let filmRaf = 0;
  let lastUiKey = "";
  /** When set, HUD owns the film until the user scrolls away from that progress. */
  let filmHudHold = false;
  let filmHudHoldProgress = 0;
  let filmTweenRaf = 0;
  let filmAnimating = false;
  /** True while HUD is programmatically moving window scroll + film together. */
  let filmScrollSyncing = false;
  /** Scroll/film → HUD mute (set by HUD demo init; no film re-seek). */
  let applyHudMuteFromFilm = null;
  let lastFilmDrivenHudMuted = null;

  const filmEndTime = () => (filmDuration > 0 ? Math.max(0, filmDuration - 0.04) : 0);

  /** Document Y that maps to film progress p (0 = live / track start, 1 = muted / track end). */
  const scrollYForProgress = (p) => {
    if (!scrollFilmTrack) return window.scrollY;
    const trackTop = scrollFilmTrack.getBoundingClientRect().top + window.scrollY;
    const range = Math.max(1, scrollFilmTrack.offsetHeight - window.innerHeight);
    return trackTop + clamp01(p) * range;
  };

  const applyFilmTime = (time, { force = false } = {}) => {
    filmTargetTime = time;
    heroFilms.forEach((video) => {
      if (!video || !Number.isFinite(video.duration) || video.duration <= 0) return;
      // Skip while a previous seek is still decoding (prevents seek storms)
      if (!force && video.seeking) return;
      const next = Math.min(Math.max(0, time), Math.max(0, video.duration - 0.04));
      if (!force && Math.abs(video.currentTime - next) < 0.025) return;
      try {
        video.currentTime = next;
      } catch (_) {}
    });
  };

  // After each seek completes, snap to latest scroll target if we drifted
  heroFilms.forEach((video) => {
    video.addEventListener("seeked", () => {
      if (filmAnimating) return;
      if (Math.abs(filmTargetTime - video.currentTime) > 0.05 && !video.seeking) {
        try {
          video.currentTime = Math.min(
            Math.max(0, filmTargetTime),
            Math.max(0, video.duration - 0.04)
          );
        } catch (_) {}
      }
    });
  });

  const updateScrollFilmUi = (p) => {
    if (scrollFilmBar) scrollFilmBar.style.transform = `scaleX(${p})`;
    if (heroMedia) heroMedia.style.setProperty("--scroll-p", String(p));
    document.documentElement.style.setProperty("--film-p", String(p));

    const state = stateForProgress(p);
    if (state.key !== lastUiKey) {
      lastUiKey = state.key;
      if (scrollFilmStateLabel) scrollFilmStateLabel.textContent = state.label;
      if (scrollFilmCaption) scrollFilmCaption.textContent = state.caption;
      if (scrollFilmState) scrollFilmState.dataset.state = state.key;
      if (scrollFilmDot) scrollFilmDot.dataset.state = state.key;
      if (scrollFilmHint) {
        scrollFilmHint.textContent =
          p <= 0.02 ? t("js.film.hint.start", "Scroll to lock the mic") : p >= 0.98 ? t("js.film.hint.end", "Muted system-wide") : t("js.film.hint.mid", "Keep scrolling…");
      }
      if (heroMedia) heroMedia.dataset.filmState = state.key;
    }

    // Scroll down toward muted end → HUD shows Muted (no sound, no re-seek)
    const wantHudMuted = p >= 0.55;
    if (
      typeof applyHudMuteFromFilm === "function" &&
      lastFilmDrivenHudMuted !== wantHudMuted
    ) {
      lastFilmDrivenHudMuted = wantHudMuted;
      applyHudMuteFromFilm(wantHudMuted);
    }

    const ambient = document.querySelector(".hero-ambient");
    if (ambient && !prefersReducedMotion) {
      ambient.style.opacity = String(0.22 + p * 0.2);
    }
  };

  /**
   * HUD mute ↔ film + page scroll:
   * unmute → progress 0 (first frame + track start)
   * mute   → progress 1 (last frame + track end)
   * Film time and window.scrollY animate together so they stay locked.
   */
  const seekFilmToProgress = (targetP, { animate = true } = {}) => {
    const to = clamp01(targetP);
    filmHudHold = true;
    filmHudHoldProgress = to;

    const duration =
      filmDuration > 0 ? filmDuration : (heroVideo && heroVideo.duration) || 0;
    if (duration > 0) filmDuration = duration;

    const fromP =
      filmDuration > 0 ? clamp01(filmTargetTime / filmDuration) : scrollFilmProgress();
    const fromY = window.scrollY;
    const toY = scrollYForProgress(to);

    if (filmTweenRaf) {
      cancelAnimationFrame(filmTweenRaf);
      filmTweenRaf = 0;
    }

    const root = document.documentElement;
    const prevScrollBehavior = root.style.scrollBehavior;
    root.style.scrollBehavior = "auto";

    const finish = () => {
      filmTweenRaf = 0;
      filmAnimating = false;
      filmScrollSyncing = false;
      filmHudHold = true;
      filmHudHoldProgress = to;
      window.scrollTo(0, toY);
      if (filmDuration > 0) applyFilmTime(to * filmDuration, { force: true });
      updateScrollFilmUi(to);
      root.style.scrollBehavior = prevScrollBehavior;
    };

    const near =
      Math.abs(to - fromP) < 0.008 && Math.abs(toY - fromY) < 4;

    if (!animate || prefersReducedMotion || near) {
      filmAnimating = false;
      filmScrollSyncing = false;
      finish();
      return;
    }

    filmAnimating = true;
    filmScrollSyncing = true;
    const start = performance.now();
    const animMs = 560;
    const easeOutCubic = (t) => 1 - Math.pow(1 - t, 3);

    const step = (now) => {
      const t = clamp01((now - start) / animMs);
      const e = easeOutCubic(t);
      const p = fromP + (to - fromP) * e;
      const y = fromY + (toY - fromY) * e;
      window.scrollTo(0, y);
      if (filmDuration > 0) applyFilmTime(p * filmDuration, { force: true });
      updateScrollFilmUi(p);
      if (t < 1) {
        filmTweenRaf = requestAnimationFrame(step);
      } else {
        finish();
      }
    };
    filmTweenRaf = requestAnimationFrame(step);
  };

  /** HUD demo → film frame + matching scroll position. */
  const syncFilmToHudMute = (isMuted) => {
    // muted → end of track / last frame; unmuted → start / first frame
    seekFilmToProgress(isMuted ? 1 : 0, { animate: true });
  };

  const tickScrollFilm = () => {
    filmRaf = 0;
    // HUD is driving scroll+film; don't fight the tween
    if (filmAnimating || filmScrollSyncing) return;

    if (prefersReducedMotion) {
      const p = 1;
      updateScrollFilmUi(p);
      if (filmDuration > 0) applyFilmTime(filmEndTime());
      return;
    }

    const scrollP = scrollFilmProgress();

    // HUD hold: keep film at live/muted until user scrolls away
    if (filmHudHold) {
      if (Math.abs(scrollP - filmHudHoldProgress) > 0.06) {
        filmHudHold = false;
      } else {
        updateScrollFilmUi(filmHudHoldProgress);
        if (filmDuration > 0) {
          applyFilmTime(filmHudHoldProgress * filmDuration);
        }
        return;
      }
    }

    updateScrollFilmUi(scrollP);
    if (filmDuration > 0) applyFilmTime(scrollP * filmDuration);
  };

  const requestFilmTick = () => {
    if (filmRaf || filmAnimating || filmScrollSyncing) return;
    filmRaf = requestAnimationFrame(tickScrollFilm);
  };

  const initScrollFilm = () => {
    heroFilms.forEach(armVideo);

    const onMeta = () => {
      const d = (heroVideo && heroVideo.duration) || (heroAmbientVideo && heroAmbientVideo.duration) || 0;
      if (d > 0 && Number.isFinite(d)) {
        filmDuration = d;
        requestFilmTick();
      }
    };

    if (heroVideo) {
      if (heroVideo.readyState >= 1) onMeta();
      heroVideo.addEventListener("loadedmetadata", onMeta);
      // Prime first frame (some browsers need a play→pause to decode)
      heroVideo.play().then(() => {
        heroVideo.pause();
        applyFilmTime(0);
        requestFilmTick();
      }).catch(() => {
        requestFilmTick();
      });
    } else {
      requestFilmTick();
    }

    window.addEventListener("scroll", requestFilmTick, { passive: true });
    window.addEventListener("resize", requestFilmTick, { passive: true });
    requestFilmTick();
  };

  if (heroVideo || scrollFilmTrack) initScrollFilm();

  // ── Hero HUD mute demo ──────────────────────────────────────────────
  // Click the floating HUD (or menu-bar mic) to toggle mute/unmute with
  // short Web Audio cues (inspired by macOS Tink / Pop feedback).
  // Icons match the app’s SF Symbol style: mic.fill / mic.slash.fill.
  const hudDemo = document.getElementById("hudDemo");
  const hudDemoMenubar = document.getElementById("hudDemoMenubar");
  const hudDemoLabel = document.getElementById("hudDemoLabel");
  const hudDemoIcon = document.getElementById("hudDemoIcon");

  if (hudDemo && hudDemoLabel && hudDemoIcon) {
    let muted = true;
    let audioCtx = null;

    // Filled glyphs (white) — same idea as SF Symbols mic.fill / mic.slash.fill
    const ICON_UNMUTED =
      '<svg viewBox="0 0 24 24" width="56" height="56" aria-hidden="true">' +
      '<path fill="currentColor" d="M12 14c1.66 0 3-1.34 3-3V5c0-1.66-1.34-3-3-3S9 3.34 9 5v6c0 1.66 1.34 3 3 3zm5-3h2c0 3.53-2.61 6.43-6 6.92V21h-2v-3.08C7.61 17.43 5 14.53 5 11h2c0 2.76 2.24 5 5 5s5-2.24 5-5z"/>' +
      "</svg>";

    const ICON_MUTED =
      '<svg viewBox="0 0 24 24" width="56" height="56" aria-hidden="true">' +
      '<path fill="currentColor" d="M19 11h-1.7c0 .74-.16 1.43-.43 2.05l1.23 1.23c.56-.98.9-2.09.9-3.28zm-4.02.17c0-.06.02-.11.02-.17V5c0-1.66-1.34-3-3-3S9 3.34 9 5v.18l5.98 5.99zM4.27 3 3 4.27l6.01 6.01V11c0 1.66 1.33 2.99 2.99 2.99.22 0 .44-.03.65-.08l1.66 1.66c-.71.33-1.5.52-2.31.52-2.76 0-5.3-2.1-5.3-5.1H5c0 3.41 2.72 6.23 6 6.72V21h2v-3.28c.91-.13 1.77-.45 2.54-.9L19.73 21 21 19.73 4.27 3z"/>' +
      "</svg>";

    const ensureAudio = () => {
      const AC = window.AudioContext || window.webkitAudioContext;
      if (!AC) return null;
      if (!audioCtx) audioCtx = new AC();
      if (audioCtx.state === "suspended") audioCtx.resume().catch(() => {});
      return audioCtx;
    };

    /** Short click cues — mute ≈ Tink, unmute ≈ Pop. */
    const playMuteCue = (nowMuted) => {
      const ctx = ensureAudio();
      if (!ctx) return;
      const t0 = ctx.currentTime;
      const osc = ctx.createOscillator();
      const gain = ctx.createGain();
      osc.connect(gain);
      gain.connect(ctx.destination);

      if (nowMuted) {
        // Higher metallic “tink”
        osc.type = "sine";
        osc.frequency.setValueAtTime(1900, t0);
        osc.frequency.exponentialRampToValueAtTime(980, t0 + 0.07);
        gain.gain.setValueAtTime(0.0001, t0);
        gain.gain.exponentialRampToValueAtTime(0.2, t0 + 0.008);
        gain.gain.exponentialRampToValueAtTime(0.0001, t0 + 0.11);
        osc.start(t0);
        osc.stop(t0 + 0.12);
      } else {
        // Softer lower “pop”
        osc.type = "sine";
        osc.frequency.setValueAtTime(480, t0);
        osc.frequency.exponentialRampToValueAtTime(160, t0 + 0.1);
        gain.gain.setValueAtTime(0.0001, t0);
        gain.gain.exponentialRampToValueAtTime(0.26, t0 + 0.006);
        gain.gain.exponentialRampToValueAtTime(0.0001, t0 + 0.13);
        osc.start(t0);
        osc.stop(t0 + 0.14);
      }
    };

    const setHudMuted = (next, { play = true, syncFilm = true } = {}) => {
      const nextMuted = !!next;
      // Avoid redundant DOM/sound when scroll keeps reporting the same side
      if (nextMuted === muted && !syncFilm && !play) {
        lastFilmDrivenHudMuted = muted;
        return;
      }

      muted = nextMuted;
      lastFilmDrivenHudMuted = muted;
      hudDemo.classList.toggle("is-muted", muted);
      hudDemo.setAttribute("aria-pressed", muted ? "true" : "false");
      hudDemo.setAttribute(
        "aria-label",
        muted ? t("js.hud.aria.muted", "Floating HUD demo: muted. Click to unmute.") : t("js.hud.aria.unmuted", "Floating HUD demo: unmuted. Click to mute.")
      );
      hudDemoLabel.textContent = muted ? t("js.hud.muted", "Muted") : t("js.hud.unmuted", "Unmuted");
      // Replace icon entirely (avoids dual-SVG / [hidden] fights)
      hudDemoIcon.innerHTML = muted ? ICON_MUTED : ICON_UNMUTED;

      if (hudDemoMenubar) {
        hudDemoMenubar.classList.toggle("is-muted", muted);
        hudDemoMenubar.setAttribute(
          "aria-label",
          muted ? t("js.menubar.aria.muted", "Menu bar mute toggle demo: muted") : t("js.menubar.aria.unmuted", "Menu bar mute toggle demo: unmuted")
        );
      }

      // Unmute → first frame (live); mute → last frame (locked) + scroll sync
      if (syncFilm && typeof syncFilmToHudMute === "function") {
        syncFilmToHudMute(muted);
      }

      if (play) {
        playMuteCue(muted);
        hudDemo.classList.remove("is-flash");
        // restart flash animation
        void hudDemo.offsetWidth;
        hudDemo.classList.add("is-flash");
      }
    };

    // Called from scroll/film progress — visual only (no cue, no scroll jump)
    applyHudMuteFromFilm = (wantMuted) => {
      setHudMuted(wantMuted, { play: false, syncFilm: false });
    };

    const toggleHud = () => setHudMuted(!muted, { play: true, syncFilm: true });

    hudDemo.addEventListener("click", toggleHud);
    if (hudDemoMenubar) hudDemoMenubar.addEventListener("click", toggleHud);

    // Match film start frame (live / unmuted). Mute click slides to end frame.
    setHudMuted(false, { play: false, syncFilm: false });
  }

  document.querySelectorAll(".copy-btn").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const text = btn.getAttribute("data-copy") || "";
      try {
        await navigator.clipboard.writeText(text);
        const prev = btn.textContent;
        btn.textContent = t("js.copy.done", "Copied");
        btn.classList.add("copied");
        setTimeout(() => {
          btn.textContent = prev;
          btn.classList.remove("copied");
        }, 1600);
      } catch {
        btn.textContent = t("js.copy.failed", "Failed");
        setTimeout(() => {
          btn.textContent = t("js.copy.label", "Copy");
        }, 1600);
      }
    });
  });

  // Downloads
  document.querySelectorAll(".app-store-link").forEach((appStoreLink) => {
    appStoreLink.addEventListener("click", () => {
      track("download_click", { link_id: "download_app_store", outbound: true });
    });
  });

  // Latest DMG
  const dmgLink = document.getElementById("downloadDmg");
  if (dmgLink) {
    dmgLink.addEventListener("click", () => {
      track("download_click", { link_id: "download_dmg", outbound: true });
    });

    const REPO = "oochernyshev/lockmic";
    fetch(`https://api.github.com/repos/${REPO}/releases/latest`, {
      headers: { Accept: "application/vnd.github+json" },
    })
      .then((r) => (r.ok ? r.json() : Promise.reject(new Error(String(r.status)))))
      .then((release) => {
        const assets = Array.isArray(release.assets) ? release.assets : [];
        const dmg = assets.find((a) => /\.dmg$/i.test(a.name));
        if (dmg && dmg.browser_download_url) {
          dmgLink.href = dmg.browser_download_url;
          dmgLink.setAttribute("download", dmg.name);
          dmgLink.removeAttribute("target");
        }
      })
      .catch(() => {});
  }

  // Public, read-only summaries; links remain usable if either API is unavailable.
  const appStoreRating = document.getElementById("appStoreRating");
  if (appStoreRating) {
    fetch("https://itunes.apple.com/lookup?id=6813446039&entity=macSoftware&country=us")
      .then((response) => {
        if (!response.ok) throw new Error("App Store lookup failed");
        return response.json();
      })
      .then(({ results }) => {
        const app = results && results[0];
        if (!app || !Number.isFinite(app.userRatingCount)) throw new Error("Missing rating");
        const count = app.userRatingCount;
        appStoreRating.textContent = count > 0 && Number.isFinite(app.averageUserRating)
          ? t(count === 1 ? "js.rating.one" : "js.rating.other", "{avg} / 5 · {count} US ratings")
              .replace("{avg}", app.averageUserRating.toFixed(1))
              .replace("{count}", count.toLocaleString(document.documentElement.lang))
          : t("js.rating.none", "No US ratings yet");
      })
      .catch(() => { appStoreRating.textContent = t("js.rating.unavailable", "Ratings unavailable"); });
  }

  const githubStars = document.getElementById("githubStars");
  const githubStarsLabel = document.getElementById("githubStarsLabel");
  if (githubStars) {
    fetch("https://storage.googleapis.com/lockmic-11c1a-site-stats/github-stars.json")
      .then((response) => {
        if (!response.ok) throw new Error("GitHub star snapshot unavailable");
        return response.json();
      })
      .then((repo) => {
        if (!Number.isSafeInteger(repo.stargazers_count) || repo.stargazers_count < 0) throw new Error("Invalid star count");
        githubStars.textContent = repo.stargazers_count.toLocaleString(document.documentElement.lang);
        if (githubStarsLabel) githubStarsLabel.textContent = repo.stargazers_count === 1 ? t("js.stars.one", "GitHub star") : t("js.stars.other", "GitHub stars");
      })
      .catch(() => {
        githubStars.textContent = "—";
        if (githubStarsLabel) githubStarsLabel.textContent = t("js.stars.unavailable", "Star count unavailable");
      });
  }
})();

// Language menu: close on outside click or Escape.
(() => {
  const menu = document.getElementById("langMenu");
  if (!menu) return;
  document.addEventListener("click", (e) => { if (menu.open && !menu.contains(e.target)) menu.open = false; });
  // Put the visitor's browser language first in the list.
  const panel = menu.querySelector(".lang-menu-panel");
  const links = Array.from(panel.querySelectorAll("a"));
  const byTag = new Map(links.map((a) => [(a.getAttribute("hreflang") || "en").toLowerCase(), a]));
  const pick = (tag) => {
    const t = tag.toLowerCase();
    const [base, region] = t.split("-");
    if (byTag.has(t)) return byTag.get(t);
    if (base === "zh") return byTag.get(/^(tw|hk|mo)$/.test(region || "") || t.includes("hant") ? "zh-hant" : "zh-hans");
    if (base === "pt") return byTag.get(region === "br" ? "pt-br" : "pt") || byTag.get("pt-br");
    if (base === "no" || base === "nn") return byTag.get("nb");
    return byTag.get(base);
  };
  let match = null;
  for (const tag of navigator.languages || [navigator.language || "en"]) {
    match = pick(tag);
    if (match) break;
  }
  if (match) {
    match.classList.add("suggested");
    match.title = "\u2726 " + (navigator.language || "");
    panel.insertBefore(match, panel.firstChild);
  }
  document.addEventListener("keydown", (e) => { if (e.key === "Escape" && menu.open) { menu.open = false; menu.querySelector("summary").focus(); } });
})();

// Language switch: flip the visible text into the new language, then load the page.
(() => {
  const links = document.querySelectorAll(".lang-menu-panel a, .lang-switcher a");
  if (!links.length || !window.fetch || !Element.prototype.animate) return;
  const reduce = window.matchMedia("(prefers-reduced-motion: reduce)");
  const SCROLL_KEY = "lockmic-lang-scroll";
  try {
    const saved = sessionStorage.getItem(SCROLL_KEY);
    if (saved) {
      sessionStorage.removeItem(SCROLL_KEY);
      const y = parseInt(saved, 10);
      if (y > 0) window.addEventListener("load", () => window.scrollTo(0, y), { once: true });
    }
  } catch (e) { /* storage unavailable */ }

  const FLIP_MAX = 36;
  const visible = (el) => {
    const r = el.getBoundingClientRect();
    return r.width > 0 && r.height > 0 && r.bottom > 0 && r.top < window.innerHeight;
  };
  const textNodes = (root) => {
    const out = [];
    const w = (root.ownerDocument || document).createTreeWalker(root, NodeFilter.SHOW_TEXT);
    for (let n = w.nextNode(); n; n = w.nextNode()) if (n.nodeValue.trim()) out.push(n);
    return out;
  };

  // Replace one text node by a wrapper holding per-character spans that flip to the new text.
  function flipShort(node, text, delay) {
    const old = Array.from(node.nodeValue);
    const next = Array.from(text);
    const wrap = document.createElement("span");
    wrap.style.display = "inline";
    node.parentNode.replaceChild(wrap, node);
    const n = Math.max(old.length, next.length);
    for (let i = 0; i < n; i++) {
      const s = document.createElement("span");
      s.style.display = "inline-block";
      s.style.whiteSpace = "pre";
      s.textContent = old[i] === undefined ? "" : old[i];
      wrap.appendChild(s);
      s.animate([{ transform: "perspective(500px) rotateX(0deg)" }, { transform: "perspective(500px) rotateX(90deg)" }],
        { duration: 180, delay: delay + i * 28, easing: "ease-in", fill: "both" }).onfinish = () => {
        s.textContent = next[i] === undefined ? "" : next[i];
        s.animate([{ transform: "perspective(500px) rotateX(-90deg)" }, { transform: "perspective(500px) rotateX(0deg)" }],
          { duration: 220, easing: "ease-out", fill: "both" });
      };
    }
  }

  // Long text: scramble left to right into the new text.
  function scrambleLong(node, text, delay) {
    const target = Array.from(text);
    const pool = target.filter((c) => c.trim());
    if (!pool.length) { node.nodeValue = text; return; }
    const start = performance.now() + delay;
    const dur = 650;
    const step = (now) => {
      if (now < start) { requestAnimationFrame(step); return; }
      const p = Math.min((now - start) / dur, 1);
      const cut = Math.floor(p * target.length);
      let out = "";
      for (let i = 0; i < target.length; i++) out += i < cut || !target[i].trim() ? target[i] : pool[Math.floor(Math.random() * pool.length)];
      node.nodeValue = out;
      if (p < 1) requestAnimationFrame(step); else node.nodeValue = text;
    };
    requestAnimationFrame(step);
  }

  async function switchTo(href) {
    const res = await fetch(href, { credentials: "same-origin" });
    if (!res.ok) throw new Error("page unavailable");
    const doc = new DOMParser().parseFromString(await res.text(), "text/html");
    const byId = new Map();
    doc.querySelectorAll("[data-i18n]").forEach((n) => byId.set(n.getAttribute("data-i18n"), n));
    let count = 0;
    for (const el of Array.from(document.querySelectorAll("[data-i18n]"))) {
      if (count > 70) break;
      const other = byId.get(el.getAttribute("data-i18n"));
      if (!other || !visible(el)) continue;
      const from = textNodes(el);
      const to = textNodes(other);
      if (!from.length || from.length !== to.length) continue; // structure differs: leave it, the page load fixes it
      from.forEach((node, k) => {
        const text = to[k].nodeValue;
        if (text === node.nodeValue) return;
        const delay = count++ * 30;
        if (Array.from(text).length <= FLIP_MAX && node.nodeValue.length <= FLIP_MAX * 2) flipShort(node, text, delay);
        else scrambleLong(node, text, delay);
      });
    }
    return Math.min(count * 30, 900) + 900;
  }

  links.forEach((a) => a.addEventListener("click", (e) => {
    if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
    if (a.hasAttribute("aria-current") || reduce.matches) return;
    e.preventDefault();
    const href = a.getAttribute("href");
    const menu = document.getElementById("langMenu");
    if (menu) menu.open = false;
    const go = () => {
      try { sessionStorage.setItem(SCROLL_KEY, String(Math.round(window.scrollY))); } catch (err) { /* ignore */ }
      window.location.href = href;
    };
    switchTo(href).then((ms) => setTimeout(go, ms)).catch(go);
  }));
})();
