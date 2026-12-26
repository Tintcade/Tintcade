import SymbolIcon from "./SymbolIcon";
import { useEffect, useRef, useState } from "react";
import type { CSSProperties } from "react";
import arrow from "@material-symbols/svg-400/rounded/arrow_forward-fill.svg?raw";
import addIcon from "@material-symbols/svg-400/rounded/add-fill.svg?raw";
import homeIcon from "@material-symbols/svg-400/rounded/home-fill.svg?raw";
import libraryIcon from "@material-symbols/svg-400/rounded/library_books-fill.svg?raw";
import searchIcon from "@material-symbols/svg-400/rounded/search-fill.svg?raw";
import settingsIcon from "@material-symbols/svg-400/rounded/settings-fill.svg?raw";
import storeIcon from "@material-symbols/svg-400/rounded/storefront-fill.svg?raw";
import personIcon from "@material-symbols/svg-400/rounded/person-fill.svg?raw";
import speaker from "@material-symbols/svg-400/rounded/volume_up-fill.svg?raw";
import mutedSpeaker from "@material-symbols/svg-400/rounded/volume_off-fill.svg?raw";
import "@material/web/button/filled-button.js";
import "@material/web/iconbutton/filled-tonal-icon-button.js";
import Setup from "./Setup";
import Pages, { type Page } from "./Pages";
import { defaultConfig, loadConfig, saveConfig, type Config } from "./config";
import { loadGames, refreshSteamGames, type Game } from "./gameLibrary";
import "./App.css";

type Phase =
  | "loading"
  | "loading-fade"
  | "welcome"
  | "expanding"
  | "dimming"
  | "setup"
  | "restoring"
  | "shrinking"
  | "branding"
  | "complete";

type BrandPose = {
  left: string;
  top: string;
  size: string;
  iconWidth: string;
  gap: string;
  font: string;
  dx: string;
  dy: string;
  scale: string;
};

const startsAtCenter: BrandPose = {
  left: "0px",
  top: "0px",
  size: "28px",
  iconWidth: "21px",
  gap: "10px",
  font: "18px",
  dx: "0px",
  dy: "0px",
  scale: "1",
};

function centerBrand(): BrandPose {
  const size = Math.min(156, Math.max(72, window.innerHeight * 0.2));
  const iconWidth = size * 0.75;
  const gap = (size * 10) / 28;
  const left = (window.innerWidth - iconWidth) / 2;
  const top = (window.innerHeight - size) / 2;
  return {
    left: `${left}px`,
    top: `${top}px`,
    size: `${size}px`,
    iconWidth: `${iconWidth}px`,
    gap: `${gap}px`,
    font: `${(size * 18) / 28}px`,
    dx: `${76 - left}px`,
    dy: `${46 - top}px`,
    scale: String(28 / size),
  };
}

function mergeFresh(old: Game[], fresh: Game[]): Game[] {
  const byId = new Map(old.map((game) => [game.id, game]));
  return fresh.map((game) => {
    const current = byId.get(game.id);
    if (!current) return game;
    return {
      ...game,
      name: current.name,
      favorite: current.favorite,
      description: current.description,
      genres: current.genres,
      ...(current.achievements ? { achievements: current.achievements } : {}),
      ...(current.achievementTotal
        ? { achievementTotal: current.achievementTotal }
        : {}),
      art: { ...game.art, ...current.art },
    };
  });
}

const ART_WAIT = 1500;

function preloadArt(games: Game[]): Promise<void> {
  const urls = new Set<string>();
  for (const game of games) {
    for (const url of [
      game.art.wide,
      game.art.cover,
      game.art.logo,
      game.art.background,
      game.art.icon,
    ]) {
      if (url && !url.startsWith("data:")) urls.add(url);
    }
  }
  const queue = [...urls];
  if (queue.length === 0) return Promise.resolve();
  return new Promise((resolve) => {
    let index = 0;
    let active = 0;
    let done = false;
    const finish = () => {
      if (done) return;
      done = true;
      window.clearTimeout(timer);
      resolve();
    };
    const timer = window.setTimeout(finish, ART_WAIT);
    const next = () => {
      if (done) return;
      if (index >= queue.length && active === 0) {
        finish();
        return;
      }
      while (active < 6 && index < queue.length) {
        const image = new Image();
        image.decoding = "async";
        active += 1;
        const end = () => {
          active -= 1;
          next();
        };
        image.onload = end;
        image.onerror = end;
        image.src = queue[index];
        index += 1;
      }
    };
    next();
  });
}

const pages: { label: Page; icon: string }[] = [
  { label: "Home", icon: homeIcon },
  { label: "Library", icon: libraryIcon },
  { label: "Stores", icon: storeIcon },
  { label: "Settings", icon: settingsIcon },
  { label: "Add game", icon: addIcon },
];

function App() {
  const [phase, setPhase] = useState<Phase>("loading");
  const [page, setPage] = useState<Page>("Home");
  const [detail, setDetail] = useState<{
    id: number;
    origin: Page;
    trigger: string;
  } | null>(null);
  const [playing, setPlaying] = useState(false);
  const [config, setConfig] = useState<Config | null>(null);
  const [brand, setBrand] = useState<BrandPose>(startsAtCenter);
  const [brandFall, setBrandFall] = useState(false);
  const [games, setGames] = useState<Game[]>([]);
  const [gamesLoaded, setGamesLoaded] = useState(false);
  const [steamError, setSteamError] = useState("");
  const [loadError, setLoadError] = useState("");
  const [libraryVersion, setLibraryVersion] = useState(0);
  const [previousPage, setPreviousPage] = useState<Page | null>(null);
  const music = useRef<HTMLAudioElement>(null);
  const userPaused = useRef(false);
  const drop = useRef<HTMLDivElement>(null);
  const pageIndex = pages.findIndex(({ label }) => label === page);

  useEffect(() => {
    let cancelled = false;
    loadConfig()
      .then((loaded) => {
        if (cancelled) return;
        setConfig(loaded);
      })
      .catch(() => {
        if (cancelled) return;
        setConfig(defaultConfig);
      });
    return () => {
      cancelled = true;
    };
  }, []);

  useEffect(() => {
    let active = true;
    setSteamError("");
    setLoadError("");
    loadGames()
      .then(({ games: saved, steamError: steamMessage, steamCount }) => {
        if (!active) return;
        setGames(saved);
        setSteamError(steamMessage);
        void preloadArt(saved).then(() => {
          if (active) setGamesLoaded(true);
        });
        refreshSteamGames()
          .then((fresh) => {
            if (!active || !fresh) return;
            setGames((old) => mergeFresh(old, fresh.games));
            setSteamError("");
            void preloadArt(fresh.games);
          })
          .catch((error) => {
            if (!active || steamCount > 0) return;
            setSteamError(String(error));
          });
      })
      .catch((error) => {
        if (!active) return;
        setLoadError(String(error));
        setGamesLoaded(true);
      });
    return () => {
      active = false;
    };
  }, [libraryVersion]);

  useEffect(() => {
    if (phase !== "loading" || !config || !gamesLoaded) return;
    setPhase("loading-fade");
  }, [phase, config, gamesLoaded]);

  useEffect(() => {
    if (phase !== "loading-fade") return;
    const timer = window.setTimeout(() => {
      if (config?.firstSetupCompleted) {
        setBrand(centerBrand());
        setBrandFall(true);
        setPhase("branding");
      } else {
        setPhase("welcome");
      }
    }, 420);
    return () => window.clearTimeout(timer);
  }, [phase, config]);

  useEffect(() => {
    const track = music.current;
    if (!track || !config) return;
    track.volume = config.bigPicture.volume / 100;
    if (!config.home.backgroundMusic) {
      userPaused.current = false;
      track.pause();
      return;
    }
    const loading = phase === "loading" || phase === "loading-fade";
    if (!loading && !userPaused.current && track.paused) {
      void track.play().catch(() => setPlaying(false));
    }
  }, [config, phase]);

  function start() {
    if (!drop.current || phase !== "welcome") return;
    const scale =
      (6 * Math.hypot(window.innerWidth, window.innerHeight)) /
      drop.current.offsetWidth;
    drop.current.style.setProperty("--cover-scale", String(scale));
    drop.current.style.setProperty("--shrink-scale", String(scale * 0.24));
    setPhase("expanding");
  }

  function switchPage(next: Page) {
    if (next === page) return;
    setPreviousPage(
      window.matchMedia("(prefers-reduced-motion: reduce)").matches
        ? null
        : page,
    );
    setPage(next);
  }

  function changeConfig(next: Config) {
    setConfig(next);
    void saveConfig(next).catch(() => {});
  }

  function toggleMusic() {
    const track = music.current;
    if (!track) return;
    if (track.paused) {
      userPaused.current = false;
      void track.play().catch(() => setPlaying(false));
    } else {
      userPaused.current = true;
      track.pause();
    }
  }

  function startBranding() {
    const rect = drop.current?.getBoundingClientRect();
    if (rect) {
      const size = rect.height;
      const iconWidth = size * 0.75;
      const gap = (size * 10) / 28;
      setBrand({
        left: `${rect.left}px`,
        top: `${rect.top}px`,
        size: `${size}px`,
        iconWidth: `${iconWidth}px`,
        gap: `${gap}px`,
        font: `${(size * 18) / 28}px`,
        dx: `${76 - rect.left}px`,
        dy: `${46 - rect.top}px`,
        scale: String(28 / size),
      });
    }
    setBrandFall(false);
    setPhase("branding");
  }

  function reloadLibrary() {
    setLibraryVersion((version) => version + 1);
  }

  return (
    <main className={`screen ${phase === "setup" ? "setup-phase" : phase}`}>
      <audio
        ref={music}
        src="/assets/music/home.mp3"
        loop
        onLoadedMetadata={(event) => {
          event.currentTarget.volume = 0.35;
        }}
        onPlay={() => setPlaying(true)}
        onPause={() => setPlaying(false)}
      />
      {phase === "welcome" && (
        <section className="intro" aria-labelledby="welcome-title">
          <h1 id="welcome-title">Welcome to Tintcade</h1>
          <md-filled-button className="start" onClick={start} trailingIcon>
            Get Started
            <SymbolIcon slot="icon" src={arrow} />
          </md-filled-button>
        </section>
      )}
      {phase === "setup" && config && (
        <Setup
          config={config}
          onChange={setConfig}
          onFinish={() => setPhase("restoring")}
        />
      )}
      {(phase === "loading" || phase === "loading-fade") && (
        <div
          className={`loading-screen${phase === "loading-fade" ? " fading" : ""}`}
          role="status"
          aria-label="Loading games"
        >
          <div className="loading-brand">
            <svg className="brand-mark" viewBox="112 64 288 384" aria-hidden="true">
              <use href="/logo.svg#droplet" />
              <use href="/logo.svg#play" />
            </svg>
            <span className="loading-name">Tintcade</span>
          </div>
          <p className="loading-label">
            <span className="loading-spinner" aria-hidden="true" />
            Loading games…
          </p>
        </div>
      )}
      {phase === "branding" && (
        <div
          className={`brand-intro${brandFall ? " falling" : ""}`}
          aria-hidden="true"
          style={
            {
              "--brand-left": brand.left,
              "--brand-top": brand.top,
              "--brand-size": brand.size,
              "--brand-icon-width": brand.iconWidth,
              "--brand-gap": brand.gap,
              "--brand-font": brand.font,
              "--brand-dx": brand.dx,
              "--brand-dy": brand.dy,
              "--brand-scale": brand.scale,
            } as CSSProperties
          }
          onAnimationEnd={(event) => {
            if (event.animationName === "brand-move") setPhase("complete");
          }}
        >
          <svg className="brand-mark" viewBox="112 64 288 384">
            <use href="/logo.svg#droplet" />
            <use href="/logo.svg#play" />
          </svg>
          <span className="brand-word">
            <span className="brand-name">Tintcade</span>
          </span>
        </div>
      )}
      {phase === "complete" && config && (
        <div className="shell">
          <header className="app-header">
            <div className="brand">
              <svg
                className="brand-mark"
                viewBox="112 64 288 384"
                aria-hidden="true"
              >
                <use href="/logo.svg#droplet" />
                <use href="/logo.svg#play" />
              </svg>
              <span className="brand-name">Tintcade</span>
            </div>
            <label className="search">
              <SymbolIcon src={searchIcon} />
              <input
                type="search"
                placeholder="Search games"
                aria-label="Search games"
              />
            </label>
            <span className="avatar" role="img" aria-label="Profile">
              <SymbolIcon src={personIcon} />
            </span>
          </header>
          <Pages
            detail={detail}
            onOpenGame={(id, trigger) => {
              setDetail({ id, origin: page, trigger });
              switchPage("Library");
            }}
            onBack={() => {
              if (!detail) return;
              setDetail(null);
              switchPage(detail.origin);
              requestAnimationFrame(() => {
                const trigger =
                  document.getElementById(detail.trigger) ??
                  document.querySelector<HTMLElement>(
                    '.dock-item[aria-current="page"]',
                  );
                trigger?.focus();
              });
            }}
            pages={pages}
            activeIndex={pageIndex}
            previousPage={previousPage}
            onSlideEnd={() => setPreviousPage(null)}
            config={config}
            onChange={changeConfig}
            onNavigate={switchPage}
            games={games}
            setGames={setGames}
            loaded={gamesLoaded}
            loadError={loadError}
            steamError={steamError}
            libraryVersion={libraryVersion}
            onReloadLibrary={reloadLibrary}
          />
          <nav
            className="dock"
            aria-label="Main"
            style={{ "--dock-index": pageIndex } as CSSProperties}
          >
            <span className="dock-indicator" aria-hidden="true" />
            {pages.map(({ label, icon }) => (
              <button
                key={label}
                type="button"
                className="dock-item"
                aria-label={label}
                title={label}
                aria-current={page === label ? "page" : undefined}
                onClick={() => {
                  setDetail(null);
                  switchPage(label);
                }}
              >
                <SymbolIcon src={icon} />
              </button>
            ))}
          </nav>
        </div>
      )}
      {phase !== "loading" &&
        phase !== "loading-fade" &&
        phase !== "complete" &&
        phase !== "branding" && (
        <div className="mark" aria-hidden="true">
          <div className="landing">
            <div
              className="drop"
              ref={drop}
              onAnimationEnd={(event) => {
                switch (event.animationName) {
                  case "cover":
                    setPhase("dimming");
                    break;
                  case "soften-fill":
                    setPhase("setup");
                    break;
                  case "restore-fill":
                    setPhase("shrinking");
                    break;
                  case "uncover":
                    startBranding();
                    break;
                }
              }}
            >
              <svg viewBox="112 64 288 384">
                <use href="/logo.svg#droplet" />
              </svg>
            </div>
            <svg className="play" viewBox="112 64 288 384">
              <use href="/logo.svg#play" />
            </svg>
          </div>
        </div>
      )}
      <md-filled-tonal-icon-button
        className="sound"
        onClick={toggleMusic}
        aria-label={playing ? "Pause music" : "Play music"}
        title={playing ? "Pause music" : "Play music"}
      >
        <SymbolIcon src={playing ? speaker : mutedSpeaker} />
      </md-filled-tonal-icon-button>
    </main>
  );
}

export default App;
