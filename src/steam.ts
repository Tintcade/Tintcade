import { invoke, isTauri } from "@tauri-apps/api/core";

export type SteamAccount = {
  id: string;
  name: string;
  avatar: string;
};

export type SteamEntry = {
  appid: number;
  name: string;
  playtimeMinutes: number;
  cover: string;
  wide: string;
  icon: string | null;
  lastPlayedAt: number | null;
};

export type SteamDetails = {
  description: string;
  genres: string[];
  background: string | null;
  logo: string | null;
  achievementTotal: number | null;
  achievements: [number, number] | null;
};

export async function steamAccount(): Promise<SteamAccount | null> {
  if (!isTauri()) return null;
  return invoke<SteamAccount | null>("steam_account");
}

export async function steamLogin(): Promise<SteamAccount> {
  if (!isTauri()) {
    throw "Log in to Steam from the Tintcade desktop app.";
  }
  return invoke<SteamAccount>("steam_login");
}

export async function steamLogout(): Promise<void> {
  await invoke("steam_logout");
}

export async function steamGamesCached(): Promise<SteamEntry[]> {
  return invoke<SteamEntry[]>("steam_games_cached");
}

export async function steamGames(): Promise<SteamEntry[]> {
  return invoke<SteamEntry[]>("steam_games");
}

export async function steamGameDetails(appid: number): Promise<SteamDetails> {
  return invoke<SteamDetails>("steam_game_details", { appid });
}
