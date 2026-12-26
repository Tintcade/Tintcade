import { invoke, isTauri } from "@tauri-apps/api/core";
import {
  steamAccount,
  steamGameDetails,
  steamGames,
  steamGamesCached,
  type SteamEntry,
} from "./steam";

export const artSlots = [
  { key: "cover", label: "Cover", size: "600 × 900 px" },
  { key: "background", label: "Background", size: "3840 × 1240 px" },
  { key: "logo", label: "Logo", size: "1280 px wide or 720 px tall" },
  { key: "wide", label: "Wide cover", size: "920 × 430 px" },
  { key: "icon", label: "App icon", size: "256 × 256 px" },
] as const;
export type Artwork = Partial<Record<(typeof artSlots)[number]["key"], string>>;
export type CustomGame = {
  id: number;
  name: string;
  art: Artwork;
  favorite: boolean;
};
export type Game = CustomGame & {
  store: "Steam" | "Epic" | "Local";
  installed: boolean;
  lastPlayed?: string;
  playtime?: string;
  size?: string;
  description: string;
  genres: string[];
  achievements?: [number, number];
  achievementTotal?: number;
};

function openLibrary(): Promise<IDBDatabase> {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open("tintcade-library", 1);
    request.onupgradeneeded = () =>
      request.result.createObjectStore("games", { keyPath: "id" });
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
}

async function loadSaved(): Promise<CustomGame[]> {
  const db = await openLibrary();
  try {
    return await new Promise<CustomGame[]>((resolve, reject) => {
      const request = db.transaction("games").objectStore("games").getAll();
      request.onsuccess = () => resolve(request.result);
      request.onerror = () => reject(request.error);
    });
  } finally {
    db.close();
  }
}

type LocalEntry = CustomGame & { executable: string };

function localGame(entry: LocalEntry): Game {
  return {
    ...entry,
    store: "Local",
    installed: true,
    description: "",
    genres: [],
  };
}

function formatPlaytime(minutes: number): string | undefined {
  if (minutes <= 0) return undefined;
  const hours = Math.floor(minutes / 60);
  const rest = minutes % 60;
  if (hours && rest) return `${hours} h ${rest} m`;
  return hours ? `${hours} h` : `${rest} m`;
}

function formatLastPlayed(seconds: number | null): string | undefined {
  if (!seconds) return undefined;
  const minutes = Math.floor((Date.now() - seconds * 1000) / 60000);
  if (minutes < 1) return "Just now";
  if (minutes < 60) return `${minutes} minute${minutes === 1 ? "" : "s"} ago`;
  const hours = Math.floor(minutes / 60);
  if (hours < 24) return `${hours} hour${hours === 1 ? "" : "s"} ago`;
  const days = Math.floor(hours / 24);
  if (days === 1) return "Yesterday";
  if (days < 30) return `${days} days ago`;
  const months = Math.floor(days / 30);
  if (months < 12) return `${months} month${months === 1 ? "" : "s"} ago`;
  const years = Math.floor(days / 365);
  return `${years} year${years === 1 ? "" : "s"} ago`;
}

function steamGame(entry: SteamEntry): Game {
  return {
    id: -entry.appid,
    name: entry.name,
    store: "Steam",
    favorite: false,
    art: {
      cover: entry.cover,
      wide: entry.wide,
      ...(entry.icon ? { icon: entry.icon } : {}),
    },
    installed: false,
    playtime: formatPlaytime(entry.playtimeMinutes),
    lastPlayed: formatLastPlayed(entry.lastPlayedAt),
    description: "",
    genres: [],
  };
}

export async function loadSteamDetails(game: Game): Promise<Partial<Game>> {
  const details = await steamGameDetails(-game.id);
  const art: Artwork = {};
  if (details.background) art.background = details.background;
  if (details.logo) art.logo = details.logo;
  return {
    description: details.description,
    genres: details.genres,
    ...(details.achievementTotal
      ? { achievementTotal: details.achievementTotal }
      : {}),
    ...(details.achievements ? { achievements: details.achievements } : {}),
    art,
  };
}

export type LibraryLoad = {
  games: Game[];
  steamError: string;
  steamCount: number;
};

type BaseLibrary = {
  local: Game[];
  saved: CustomGame[];
};

async function baseLibrary(): Promise<BaseLibrary> {
  let local: LocalEntry[] = [];
  if (isTauri()) {
    local = await invoke<LocalEntry[]>("load_local_games");
  }
  let saved: CustomGame[] = [];
  try {
    saved = await loadSaved();
  } catch {
    saved = [];
  }
  return { local: local.map(localGame), saved };
}

function combine(base: BaseLibrary, steam: Game[]): Game[] {
  const merged = steam.map((game) => {
    const record = base.saved.find((item) => item.id === game.id);
    return record ? { ...game, ...record } : game;
  });
  return [...base.local, ...merged];
}

// Read the saved Steam game list first so the loading screen closes fast.
export async function loadGames(): Promise<LibraryLoad> {
  const base = await baseLibrary();
  let steam: Game[] = [];
  let steamError = "";
  if (isTauri()) {
    try {
      const account = await steamAccount();
      if (account) {
        steam = (await steamGamesCached()).map(steamGame);
      }
    } catch (error) {
      steamError = String(error);
    }
  }
  return {
    games: combine(base, steam),
    steamError,
    steamCount: steam.length,
  };
}

// Check Steam for new games after launch, then update the saved list.
export async function refreshSteamGames(): Promise<LibraryLoad | null> {
  if (!isTauri()) return null;
  const account = await steamAccount();
  if (!account) return null;
  const base = await baseLibrary();
  const steam = (await steamGames()).map(steamGame);
  return {
    games: combine(base, steam),
    steamError: "",
    steamCount: steam.length,
  };
}

export async function pickGame(): Promise<Game | null> {
  const selected = await invoke<LocalEntry | null>("pick_game");
  return selected ? localGame(selected) : null;
}

export async function playGame(game: Game): Promise<string> {
  if (game.store === "Local") {
    await invoke("launch_game", { id: game.id });
    return `Launching ${game.name}…`;
  }
  if (game.store === "Steam") {
    return game.installed
      ? `Launching ${game.name}…`
      : "Installing Steam games from Tintcade is not built yet.";
  }
  return game.installed
    ? `Launching ${game.name}…`
    : "Installing this game is not built yet.";
}

export async function showGameFolder(game: Game): Promise<string> {
  if (game.store !== "Local") return "This game has no install folder yet.";
  await invoke("show_game_folder", { id: game.id });
  return "";
}

export async function saveGame(game: Game) {
  const { id, name, art, favorite } = game;
  if (game.store === "Local") {
    await invoke("update_local_game", { id, name, art, favorite });
    return;
  }
  const db = await openLibrary();
  try {
    await new Promise<void>((resolve, reject) => {
      const tx = db.transaction("games", "readwrite");
      tx.oncomplete = () => resolve();
      tx.onabort = () => reject(tx.error);
      tx.objectStore("games").put({ id, name, art, favorite });
    });
  } finally {
    db.close();
  }
}
