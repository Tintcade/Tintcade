use serde::{Deserialize, Serialize};
use std::fs;
use std::io::ErrorKind;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};
use tauri::Manager;

const LOGIN_WINDOW: &str = "steam-login";
const LOGIN_PAGE: &str = "https://steamcommunity.com/my/";
const LOGIN_TIMEOUT: Duration = Duration::from_secs(300);
const STEAM_CDN: &str = "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps";
const STEAM_FASTLY: &str = "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps";
const STEAM_ICONS: &str = "https://media.steampowered.com/steamcommunity/public/images/apps";
const STEAMCMD_API: &str = "https://api.steamcmd.net/v1/info";
const CACHE_VERSION: u32 = 1;
const DETAILS_MAX_AGE: Duration = Duration::from_secs(24 * 60 * 60);

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct SteamSession {
    id: String,
    name: String,
    avatar: String,
    access_token: String,
    web_cookie: String,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SteamAccount {
    id: String,
    name: String,
    avatar: String,
}

impl SteamAccount {
    fn from_session(session: &SteamSession) -> Self {
        Self {
            id: session.id.clone(),
            name: session.name.clone(),
            avatar: session.avatar.clone(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SteamGame {
    appid: u32,
    name: String,
    playtime_minutes: u32,
    cover: String,
    wide: String,
    icon: Option<String>,
    last_played_at: Option<u64>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct SteamDetails {
    description: String,
    genres: Vec<String>,
    background: Option<String>,
    logo: Option<String>,
    achievement_total: Option<u32>,
    achievements: Option<[u32; 2]>,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct SteamCache {
    version: u32,
    account_id: String,
    games: Vec<SteamGame>,
    details: std::collections::HashMap<String, CachedDetails>,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CachedDetails {
    fetched_at: u64,
    details: SteamDetails,
}

fn session_path(app: &tauri::AppHandle) -> Result<PathBuf, String> {
    Ok(super::config_path(app)?.with_file_name("steam.json"))
}

fn cache_path(app: &tauri::AppHandle) -> Result<PathBuf, String> {
    Ok(super::config_path(app)?.with_file_name("steam-cache.json"))
}

fn unix_now() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|elapsed| elapsed.as_secs())
        .unwrap_or(0)
}

fn read_cache(path: &Path) -> Option<SteamCache> {
    let text = fs::read_to_string(path).ok()?;
    let cache: SteamCache = serde_json::from_str(&text).ok()?;
    if cache.version != CACHE_VERSION {
        return None;
    }
    Some(cache)
}

fn write_cache(path: &Path, cache: &SteamCache) -> Result<(), String> {
    let dir = path.parent().ok_or("Missing cache folder.")?;
    fs::create_dir_all(dir).map_err(|e| format!("Could not create the cache folder: {e}"))?;
    let json = serde_json::to_string(cache).map_err(|e| e.to_string())?;
    let temp = path.with_extension("json.tmp");
    fs::write(&temp, json).map_err(|e| format!("Could not save the Steam cache: {e}"))?;
    fs::rename(&temp, path).map_err(|e| {
        let _ = fs::remove_file(&temp);
        format!("Could not replace the Steam cache: {e}")
    })
}

fn cache_for_account(path: &Path, account_id: &str) -> SteamCache {
    read_cache(path)
        .filter(|cache| cache.account_id == account_id)
        .unwrap_or_else(|| SteamCache {
            version: CACHE_VERSION,
            account_id: account_id.to_string(),
            ..Default::default()
        })
}

fn store_games_cache(path: &Path, account_id: &str, games: &[SteamGame]) -> Result<(), String> {
    let mut cache = cache_for_account(path, account_id);
    cache.version = CACHE_VERSION;
    cache.games = games.to_vec();
    write_cache(path, &cache)
}

fn cached_games(path: &Path, account_id: &str) -> Vec<SteamGame> {
    read_cache(path)
        .filter(|cache| cache.account_id == account_id)
        .map(|cache| cache.games)
        .unwrap_or_default()
}

fn cached_details(
    path: &Path,
    account_id: &str,
    appid: u32,
    max_age: Option<Duration>,
) -> Option<SteamDetails> {
    if account_id.is_empty() {
        return None;
    }
    let cache = read_cache(path)?;
    if cache.account_id != account_id {
        return None;
    }
    let entry = cache.details.get(&appid.to_string())?;
    if let Some(max_age) = max_age {
        if unix_now().saturating_sub(entry.fetched_at) > max_age.as_secs() {
            return None;
        }
    }
    Some(entry.details.clone())
}

fn store_details_cache(
    path: &Path,
    account_id: &str,
    appid: u32,
    details: &SteamDetails,
) -> Result<(), String> {
    if account_id.is_empty() {
        return Ok(());
    }
    let mut cache = cache_for_account(path, account_id);
    cache.version = CACHE_VERSION;
    cache.details.insert(
        appid.to_string(),
        CachedDetails {
            fetched_at: unix_now(),
            details: details.clone(),
        },
    );
    write_cache(path, &cache)
}

fn read_session(path: &Path) -> Result<Option<SteamSession>, String> {
    match fs::read_to_string(path) {
        Ok(text) => serde_json::from_str::<SteamSession>(&text)
            .map(Some)
            .map_err(|e| format!("Could not read steam.json: {e}")),
        Err(e) if e.kind() == ErrorKind::NotFound => Ok(None),
        Err(e) => Err(format!("Could not open steam.json: {e}")),
    }
}

fn write_session(path: &Path, session: &SteamSession) -> Result<(), String> {
    let dir = path.parent().ok_or("Missing Steam session folder.")?;
    fs::create_dir_all(dir).map_err(|e| format!("Could not create the config folder: {e}"))?;
    let json = serde_json::to_string_pretty(session).map_err(|e| e.to_string())?;
    fs::write(path, format!("{json}\n")).map_err(|e| format!("Could not save steam.json: {e}"))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = fs::set_permissions(path, fs::Permissions::from_mode(0o600));
    }
    Ok(())
}

fn percent_encode(value: &str) -> String {
    let mut out = String::new();
    for byte in value.bytes() {
        if byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'.' | b'_' | b'~') {
            out.push(byte as char);
        } else {
            out.push_str(&format!("%{byte:02X}"));
        }
    }
    out
}

fn percent_decode(value: &str) -> String {
    let bytes = value.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'+' => out.push(b' '),
            b'%' if i + 2 < bytes.len() => {
                let hex = std::str::from_utf8(&bytes[i + 1..i + 3]).unwrap_or("");
                match u8::from_str_radix(hex, 16) {
                    Ok(byte) => {
                        out.push(byte);
                        i += 2;
                    }
                    Err(_) => out.push(b'%'),
                }
            }
            byte => out.push(byte),
        }
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

// steamLoginSecure looks like "<steamid>%7C%7C<access token>" (an encoded "||").
fn steam_credentials(cookie: &str) -> Option<(String, String)> {
    let decoded = percent_decode(cookie);
    let (id, token) = decoded.split_once("||")?;
    let valid_id = id.len() == 17 && id.bytes().all(|b| b.is_ascii_digit());
    let token = token.trim();
    if !valid_id || token.is_empty() {
        return None;
    }
    Some((id.to_string(), token.to_string()))
}

fn fallback_name(id: &str) -> String {
    let tail: String = id
        .chars()
        .rev()
        .take(4)
        .collect::<Vec<_>>()
        .into_iter()
        .rev()
        .collect();
    format!("Steam user {tail}")
}

fn xml_unescape(value: &str) -> String {
    value
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&apos;", "'")
        .replace("&amp;", "&")
}

fn tag_value(xml: &str, tag: &str) -> Option<String> {
    let open = format!("<{tag}>");
    let close = format!("</{tag}>");
    let start = xml.find(&open)? + open.len();
    let end = start + xml[start..].find(&close)?;
    let raw = &xml[start..end];
    let text = raw
        .strip_prefix("<![CDATA[")
        .and_then(|inner| inner.strip_suffix("]]>"))
        .unwrap_or(raw);
    Some(xml_unescape(text.trim()))
}

// The community XML profile is rate limited (HTTP 429) and deprecated.
// It is best effort: a failure must not stop the login.
fn fetch_profile_xml(id: &str, cookie: &str) -> Option<(String, String)> {
    let url = format!("https://steamcommunity.com/profiles/{id}/?xml=1");
    let response = ureq::get(&url)
        .timeout(Duration::from_secs(8))
        .set("User-Agent", "Tintcade/0.1")
        .set("Cookie", &format!("steamLoginSecure={cookie}"))
        .call()
        .ok()?;
    let xml = response.into_string().ok()?;
    let name = tag_value(&xml, "steamID").filter(|name| !name.is_empty())?;
    let avatar = tag_value(&xml, "avatarFull").unwrap_or_default();
    Some((name, avatar))
}

fn owned_games_url(token: &str, id: &str) -> String {
    format!(
        "https://api.steampowered.com/IPlayerService/GetOwnedGames/v1/?format=json&access_token={}&steamid={}&include_appinfo=true&include_played_free_games=true&include_free_sub=true&language=english",
        percent_encode(token),
        percent_encode(id)
    )
}

fn cover_url(appid: u32) -> String {
    format!("{STEAM_CDN}/{appid}/library_600x900.jpg")
}

fn wide_url(appid: u32) -> String {
    format!("{STEAM_CDN}/{appid}/header.jpg")
}

fn icon_from_hash(appid: u32, hash: &str) -> Option<String> {
    let hash = hash.trim();
    if hash.is_empty() {
        return None;
    }
    let file = if hash.ends_with(".jpg") || hash.ends_with(".png") {
        hash.to_string()
    } else {
        format!("{hash}.jpg")
    };
    Some(format!("{STEAM_ICONS}/{appid}/{file}"))
}

fn value_u32(value: &serde_json::Value) -> Option<u32> {
    value
        .as_u64()
        .and_then(|n| u32::try_from(n).ok())
        .or_else(|| value.as_str().and_then(|s| s.trim().parse::<u32>().ok()))
}

fn value_text(value: &serde_json::Value) -> Option<String> {
    match value {
        serde_json::Value::String(text) => Some(text.clone()),
        serde_json::Value::Number(number) => Some(number.to_string()),
        _ => None,
    }
}

fn family_group_url(token: &str, id: &str) -> String {
    format!(
        "https://api.steampowered.com/IFamilyGroupsService/GetFamilyGroupForUser/v1/?access_token={}&steamid={}",
        percent_encode(token),
        percent_encode(id)
    )
}

fn family_library_url(token: &str, id: &str, group: &str) -> String {
    format!(
        "https://api.steampowered.com/IFamilyGroupsService/GetSharedLibraryApps/v1/?access_token={}&steamid={}&family_groupid={}&include_own=true&include_excluded=true&include_free=true&language=english",
        percent_encode(token),
        percent_encode(id),
        percent_encode(group)
    )
}

fn client_app_list_url(token: &str) -> String {
    format!(
        "https://api.steampowered.com/IClientCommService/GetClientAppList/v1/?fields=games&access_token={}&language=english",
        percent_encode(token)
    )
}

fn parse_family_group(body: &str) -> Option<String> {
    let root: serde_json::Value = serde_json::from_str(body).ok()?;
    let response = root.get("response")?;
    if response
        .get("is_not_member_of_any_group")
        .and_then(serde_json::Value::as_bool)
        == Some(true)
    {
        return None;
    }
    response
        .get("family_groupid")
        .and_then(value_text)
        .map(|id| id.trim().to_string())
        .filter(|id| !id.is_empty())
}

fn parse_family_games(body: &str, self_id: &str) -> Result<Vec<SteamGame>, String> {
    let root: serde_json::Value = serde_json::from_str(body)
        .map_err(|_| "Steam sent an unexpected family reply.".to_string())?;
    let Some(apps) = root
        .get("response")
        .and_then(|response| response.get("apps"))
        .and_then(serde_json::Value::as_array)
    else {
        return Ok(Vec::new());
    };
    let mut games = Vec::new();
    for app in apps {
        let Some(appid) = app.get("appid").and_then(value_u32) else {
            continue;
        };
        let name = app
            .get("name")
            .and_then(serde_json::Value::as_str)
            .map(str::trim)
            .unwrap_or("");
        if name.is_empty() {
            continue;
        }
        let owned_by_me = app
            .get("owner_steamids")
            .and_then(serde_json::Value::as_array)
            .map(|owners| {
                owners
                    .iter()
                    .filter_map(value_text)
                    .any(|owner| owner.as_str() == self_id)
            })
            .unwrap_or(false);
        let exclude_reason = app.get("exclude_reason").and_then(value_u32).unwrap_or(0);
        if exclude_reason != 0 && !owned_by_me {
            continue;
        }
        let icon_hash = app
            .get("img_icon_hash")
            .and_then(serde_json::Value::as_str)
            .or_else(|| app.get("img_icon_url").and_then(serde_json::Value::as_str));
        let last_played = app
            .get("rt_last_played")
            .and_then(|value| {
                value
                    .as_u64()
                    .or_else(|| value.as_str().and_then(|s| s.parse::<u64>().ok()))
            })
            .filter(|time| *time > 0);
        games.push(SteamGame {
            appid,
            name: name.to_string(),
            playtime_minutes: app.get("rt_playtime").and_then(value_u32).unwrap_or(0),
            cover: cover_url(appid),
            wide: wide_url(appid),
            icon: icon_hash.and_then(|hash| icon_from_hash(appid, hash)),
            last_played_at: last_played,
        });
    }
    Ok(games)
}

fn parse_client_app_list(body: &str) -> Vec<SteamGame> {
    let Ok(root) = serde_json::from_str::<serde_json::Value>(body) else {
        return Vec::new();
    };
    let Some(apps) = root
        .get("response")
        .and_then(|response| response.get("apps"))
        .and_then(serde_json::Value::as_array)
    else {
        return Vec::new();
    };
    apps.iter()
        .filter_map(|app| {
            let appid = app.get("appid").and_then(value_u32)?;
            let name = app
                .get("app")
                .or_else(|| app.get("name"))
                .and_then(serde_json::Value::as_str)?
                .trim();
            if name.is_empty() {
                return None;
            }
            Some(SteamGame {
                appid,
                name: name.to_string(),
                playtime_minutes: 0,
                cover: cover_url(appid),
                wide: wide_url(appid),
                icon: None,
                last_played_at: None,
            })
        })
        .collect()
}

fn merge_steam_games(mut games: Vec<SteamGame>, extra: Vec<SteamGame>) -> Vec<SteamGame> {
    use std::collections::HashMap;
    let mut index: HashMap<u32, usize> = games
        .iter()
        .enumerate()
        .map(|(i, game)| (game.appid, i))
        .collect();
    for game in extra {
        if let Some(&i) = index.get(&game.appid) {
            let existing = &mut games[i];
            if existing.name.trim().is_empty() {
                existing.name = game.name;
            }
            if existing.playtime_minutes == 0 {
                existing.playtime_minutes = game.playtime_minutes;
            }
            if existing.icon.is_none() {
                existing.icon = game.icon;
            }
            if existing.last_played_at.is_none() {
                existing.last_played_at = game.last_played_at;
            }
        } else {
            index.insert(game.appid, games.len());
            games.push(game);
        }
    }
    games.retain(|game| !game.name.trim().is_empty());
    games.sort_by_key(|game| game.name.to_lowercase());
    games
}

fn parse_owned_games(body: &str) -> Result<Vec<SteamGame>, String> {
    #[derive(Deserialize)]
    struct Reply {
        response: Body,
    }
    #[derive(Deserialize)]
    struct Body {
        games: Option<Vec<OwnedGame>>,
        game_count: Option<u32>,
    }
    #[derive(Deserialize)]
    struct OwnedGame {
        appid: u32,
        #[serde(default)]
        name: Option<String>,
        #[serde(default)]
        playtime_forever: u32,
        #[serde(default)]
        img_icon_url: Option<String>,
        #[serde(default)]
        rtime_last_played: Option<u64>,
    }
    let reply: Reply =
        serde_json::from_str(body).map_err(|_| "Steam sent an unexpected reply.".to_string())?;
    let games = match reply.response.games {
        Some(games) => games,
        None if reply.response.game_count == Some(0) => Vec::new(),
        None => {
            return Err(
                "Steam did not return your game list. Log out and log in to Steam again."
                    .to_string(),
            )
        }
    };
    let mut out: Vec<SteamGame> = games
        .into_iter()
        .filter_map(|game| {
            let name = game.name?.trim().to_string();
            if name.is_empty() {
                return None;
            }
            Some(SteamGame {
                appid: game.appid,
                name,
                playtime_minutes: game.playtime_forever,
                cover: cover_url(game.appid),
                wide: wide_url(game.appid),
                icon: game
                    .img_icon_url
                    .as_deref()
                    .and_then(|hash| icon_from_hash(game.appid, hash)),
                last_played_at: game.rtime_last_played.filter(|time| *time > 0),
            })
        })
        .collect();
    out.sort_by_key(|game| game.name.to_lowercase());
    Ok(out)
}

fn steam_api_get(url: &str) -> Result<String, String> {
    let mut attempt = 0;
    let response = loop {
        attempt += 1;
        match ureq::get(url)
            .timeout(Duration::from_secs(15))
            .set("User-Agent", "Tintcade/0.1")
            .call()
        {
            Ok(response) => break response,
            Err(ureq::Error::Status(429, _)) if attempt < 3 => {
                std::thread::sleep(Duration::from_secs(2));
            }
            Err(ureq::Error::Status(401 | 403, _)) => {
                return Err(
                    "Steam login expired. Log out and log in to Steam again.".to_string(),
                );
            }
            Err(ureq::Error::Status(code, _)) => {
                return Err(format!("Steam could not load your games (error {code})."));
            }
            Err(ureq::Error::Transport(_)) => {
                return Err("Could not reach Steam. Check your internet connection.".to_string());
            }
        }
    };
    response
        .into_string()
        .map_err(|e| format!("Could not read the reply from Steam: {e}"))
}

fn fetch_owned_games(token: &str, id: &str) -> Result<Vec<SteamGame>, String> {
    let body = steam_api_get(&owned_games_url(token, id))?;
    parse_owned_games(&body)
}

fn fetch_family_games(token: &str, id: &str) -> Option<Vec<SteamGame>> {
    let group = parse_family_group(&steam_api_get(&family_group_url(token, id)).ok()?)?;
    let body = steam_api_get(&family_library_url(token, id, &group)).ok()?;
    parse_family_games(&body, id).ok()
}

fn fetch_client_apps(token: &str) -> Option<Vec<SteamGame>> {
    let body = steam_api_get(&client_app_list_url(token)).ok()?;
    Some(parse_client_app_list(&body))
}

fn store_item_logo_url(appid: u32, filename: &str) -> Option<String> {
    let filename = filename.trim().trim_start_matches('/');
    if filename.is_empty()
        || filename.contains("..")
        || filename.contains("://")
        || filename.contains('?')
        || filename.contains('#')
        || !filename.ends_with(".png")
    {
        return None;
    }
    Some(format!("{STEAM_FASTLY}/{appid}/{filename}"))
}

fn extract_library_logo(appid: u32, library_assets: &serde_json::Value) -> Option<String> {
    let logo = library_assets.get("library_logo")?;
    for key in ["image", "image2x"] {
        let Some(entries) = logo.get(key).and_then(serde_json::Value::as_object) else {
            continue;
        };
        for lang in ["english", "en"] {
            if let Some(name) = entries.get(lang).and_then(serde_json::Value::as_str) {
                if let Some(url) = store_item_logo_url(appid, name) {
                    return Some(url);
                }
            }
        }
        for name in entries.values().filter_map(serde_json::Value::as_str) {
            if let Some(url) = store_item_logo_url(appid, name) {
                return Some(url);
            }
        }
    }
    None
}

fn parse_steamcmd_logo(appid: u32, body: &str) -> Option<String> {
    let root: serde_json::Value = serde_json::from_str(body).ok()?;
    let app = root.get("data")?.get(appid.to_string())?;
    let library_assets = app.get("common")?.get("library_assets_full")?;
    extract_library_logo(appid, library_assets)
}

fn fetch_steamcmd_logo(appid: u32) -> Option<String> {
    let url = format!("{STEAMCMD_API}/{appid}");
    let response = ureq::get(&url)
        .timeout(Duration::from_secs(5))
        .set("User-Agent", "Tintcade/0.1")
        .call()
        .ok()?;
    let body = response.into_string().ok()?;
    parse_steamcmd_logo(appid, &body)
}

fn is_steam_asset_hash(name: &str) -> bool {
    name.len() == 40 && name.bytes().all(|b| b.is_ascii_hexdigit())
}

fn local_library_logo_in(root: &Path, appid: u32) -> Option<String> {
    let cache = root
        .join("appcache")
        .join("librarycache")
        .join(appid.to_string());
    let entries = fs::read_dir(&cache).ok()?;
    let mut best: Option<(std::time::SystemTime, String)> = None;
    for entry in entries.flatten() {
        let dir = entry.path();
        if !dir.is_dir() {
            continue;
        }
        let hash = entry.file_name().to_string_lossy().to_string();
        if !is_steam_asset_hash(&hash) {
            continue;
        }
        let logo = dir.join("logo.png");
        let Ok(meta) = fs::metadata(&logo) else {
            continue;
        };
        if !meta.is_file() {
            continue;
        }
        let modified = meta.modified().unwrap_or(std::time::UNIX_EPOCH);
        if best.as_ref().map_or(true, |(time, _)| modified > *time) {
            best = Some((modified, format!("{STEAM_FASTLY}/{appid}/{hash}/logo.png")));
        }
    }
    best.map(|(_, url)| url)
}

fn steam_install_roots() -> Vec<PathBuf> {
    let mut roots: Vec<PathBuf> = Vec::new();
    if let Ok(home) = std::env::var("HOME") {
        let home = PathBuf::from(home);
        roots.push(home.join(".steam/steam"));
        roots.push(home.join(".steam/root"));
        roots.push(home.join(".local/share/Steam"));
        roots.push(home.join(".var/app/com.valvesoftware.Steam/.local/share/Steam"));
        roots.push(home.join("Library/Application Support/Steam"));
    }
    if let Ok(dir) = std::env::var("STEAM_DIR") {
        roots.push(PathBuf::from(dir));
    }
    #[cfg(target_os = "windows")]
    {
        for var in ["ProgramFiles(x86)", "ProgramFiles"] {
            if let Ok(dir) = std::env::var(var) {
                roots.push(PathBuf::from(dir).join("Steam"));
            }
        }
    }
    roots.retain(|root| root.is_dir());
    roots
}

fn local_library_logo(appid: u32) -> Option<String> {
    steam_install_roots()
        .into_iter()
        .find_map(|root| local_library_logo_in(&root, appid))
}

fn is_plain_logo(appid: u32, logo: &str) -> bool {
    logo == format!("{STEAM_FASTLY}/{appid}/logo.png")
        || logo == format!("{STEAM_CDN}/{appid}/logo.png")
}

// Strip tags, decode entities and collapse whitespace from store descriptions.
fn clean_description(text: &str) -> String {
    let mut stripped = String::new();
    let mut in_tag = false;
    for c in text.chars() {
        match c {
            '<' => in_tag = true,
            '>' => in_tag = false,
            _ if !in_tag => stripped.push(c),
            _ => {}
        }
    }
    xml_unescape(&stripped)
        .replace('\u{a0}', " ")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

fn parse_store_details(appid: u32, body: &str) -> Result<SteamDetails, String> {
    let root: serde_json::Value = serde_json::from_str(body)
        .map_err(|_| "Steam sent an unexpected store reply.".to_string())?;
    let entry = root
        .get(appid.to_string())
        .ok_or("Steam has no store details for this game.")?;
    if entry.get("success").and_then(serde_json::Value::as_bool) != Some(true) {
        return Err("Steam has no store details for this game.".into());
    }
    let data = entry
        .get("data")
        .ok_or("Steam has no store details for this game.")?;
    let description = data
        .get("short_description")
        .and_then(serde_json::Value::as_str)
        .map(clean_description)
        .unwrap_or_default();
    let genres = data
        .get("genres")
        .and_then(serde_json::Value::as_array)
        .map(|items| {
            items
                .iter()
                .filter_map(|genre| genre.get("description").and_then(serde_json::Value::as_str))
                .map(clean_description)
                .filter(|genre| !genre.is_empty())
                .collect()
        })
        .unwrap_or_default();
    let achievement_total = data
        .get("achievements")
        .and_then(|achievements| achievements.get("total"))
        .and_then(serde_json::Value::as_u64)
        .filter(|total| *total > 0)
        .map(|total| total as u32);
    let hero = format!("{STEAM_CDN}/{appid}/library_hero.jpg");
    let logo = data
        .get("library_assets_full")
        .and_then(|assets| extract_library_logo(appid, assets))
        .unwrap_or_else(|| format!("{STEAM_FASTLY}/{appid}/logo.png"));
    Ok(SteamDetails {
        description,
        genres,
        background: Some(hero),
        logo: Some(logo),
        achievement_total,
        achievements: None,
    })
}

fn fetch_store_details(appid: u32) -> Result<SteamDetails, String> {
    let url = format!("https://store.steampowered.com/api/appdetails?appids={appid}&l=english");
    let mut attempt = 0;
    let response = loop {
        attempt += 1;
        match ureq::get(&url)
            .timeout(Duration::from_secs(15))
            .set("User-Agent", "Tintcade/0.1")
            .call()
        {
            Ok(response) => break response,
            Err(ureq::Error::Status(429, _)) if attempt < 3 => {
                std::thread::sleep(Duration::from_secs(2));
            }
            Err(ureq::Error::Status(code, _)) => {
                return Err(format!("Steam could not load game details (error {code})."));
            }
            Err(ureq::Error::Transport(_)) => {
                return Err("Could not reach Steam. Check your internet connection.".to_string());
            }
        }
    };
    let body = response
        .into_string()
        .map_err(|e| format!("Could not read the reply from Steam: {e}"))?;
    parse_store_details(appid, &body)
}

// The community achievements page embeds its data in a script tag.
fn parse_unlocked_achievements(html: &str) -> Option<u32> {
    let marker = "id=\"valve-ssr-data\"";
    let start = html.find(marker)?;
    let json_start = start + html[start..].find('>')? + 1;
    let json_end = json_start + html[json_start..].find("</script>")?;
    let root: serde_json::Value = serde_json::from_str(html[json_start..json_end].trim()).ok()?;
    let loader = root
        .get("loaderData")
        .and_then(serde_json::Value::as_array)?;
    let logged_in = loader
        .first()
        .and_then(serde_json::Value::as_str)
        .and_then(|text| serde_json::from_str::<serde_json::Value>(text).ok())
        .and_then(|data| data.get("steamid").and_then(serde_json::Value::as_str).map(|id| id != "0" && !id.is_empty()))
        .unwrap_or(false);
    let query_data = root
        .get("renderContext")
        .and_then(|context| context.get("queryData"))
        .and_then(serde_json::Value::as_str)
        .and_then(|text| serde_json::from_str::<serde_json::Value>(text).ok())?;
    for query in query_data.get("queries")?.as_array()? {
        let Some(key) = query.get("queryKey").and_then(serde_json::Value::as_array) else {
            continue;
        };
        let is_user_achievements = key.first().and_then(serde_json::Value::as_str)
            == Some("achievements")
            && key.get(2).and_then(serde_json::Value::as_str) == Some("user_achievements");
        if !is_user_achievements {
            continue;
        }
        let Some(achievements) = query
            .get("state")
            .and_then(|state| state.get("data"))
            .and_then(|data| data.get("achievements"))
        else {
            continue;
        };
        let count = match achievements {
            serde_json::Value::Object(map) => {
                if map.is_empty() {
                    return if logged_in { Some(0) } else { None };
                }
                map.values()
                    .filter(|value| match value {
                        serde_json::Value::Bool(done) => *done,
                        serde_json::Value::Number(number) => number.as_u64().unwrap_or(0) > 0,
                        serde_json::Value::Object(fields) => {
                            fields.get("achieved").and_then(serde_json::Value::as_bool) == Some(true)
                                || fields.get("unlocked").and_then(serde_json::Value::as_bool) == Some(true)
                        }
                        _ => false,
                    })
                    .count()
            }
            serde_json::Value::Array(items) => {
                if items.is_empty() {
                    return if logged_in { Some(0) } else { None };
                }
                items
                    .iter()
                    .filter(|value| match value {
                        serde_json::Value::Bool(done) => *done,
                        serde_json::Value::Object(fields) => {
                            fields.get("achieved").and_then(serde_json::Value::as_bool) == Some(true)
                                || fields.get("unlocktime").and_then(serde_json::Value::as_u64).unwrap_or(0) > 0
                        }
                        _ => false,
                    })
                    .count()
            }
            _ => return None,
        };
        return Some(count as u32);
    }
    None
}

fn fetch_unlocked_achievements(id: &str, cookie: &str, appid: u32) -> Option<u32> {
    if id.is_empty() || cookie.is_empty() {
        return None;
    }
    let url = format!("https://steamcommunity.com/profiles/{id}/achievements/{appid}?l=english");
    let response = ureq::get(&url)
        .timeout(Duration::from_secs(10))
        .set("User-Agent", "Tintcade/0.1")
        .set("Cookie", &format!("steamLoginSecure={cookie}"))
        .call()
        .ok()?;
    let html = response.into_string().ok()?;
    parse_unlocked_achievements(&html)
}

fn wait_for_login_cookie(
    app: &tauri::AppHandle,
    window: &tauri::WebviewWindow,
    url: &tauri::Url,
) -> Result<String, String> {
    let deadline = Instant::now() + LOGIN_TIMEOUT;
    loop {
        if Instant::now() >= deadline {
            let _ = window.close();
            return Err("Steam login timed out. Try again.".into());
        }
        if app.get_webview_window(LOGIN_WINDOW).is_none() {
            return Err("Steam login was cancelled.".into());
        }
        if let Ok(cookies) = window.cookies_for_url(url.clone()) {
            if let Some(cookie) = cookies
                .iter()
                .find(|cookie| cookie.name() == "steamLoginSecure" && !cookie.value().is_empty())
            {
                let value = cookie.value().to_string();
                if steam_credentials(&value).is_some() {
                    return Ok(value);
                }
            }
        }
        std::thread::sleep(Duration::from_millis(500));
    }
}

fn login_blocking(app: tauri::AppHandle, path: PathBuf) -> Result<SteamAccount, String> {
    if let Some(existing) = app.get_webview_window(LOGIN_WINDOW) {
        let _ = existing.close();
    }
    let url: tauri::Url = LOGIN_PAGE
        .parse()
        .map_err(|e| format!("Could not open Steam login: {e}"))?;
    let window = tauri::WebviewWindowBuilder::new(
        &app,
        LOGIN_WINDOW,
        tauri::WebviewUrl::External(url.clone()),
    )
    .title("Log in to Steam")
    .inner_size(600.0, 760.0)
    .center()
    .incognito(true)
    .build()
    .map_err(|e| format!("Could not open the Steam login window: {e}"))?;
    let cookie = wait_for_login_cookie(&app, &window, &url)?;
    let _ = window.close();
    let (id, access_token) = steam_credentials(&cookie)
        .ok_or("Steam did not return a login token. Try again.")?;
    let (name, avatar) =
        fetch_profile_xml(&id, &cookie).unwrap_or_else(|| (fallback_name(&id), String::new()));
    let session = SteamSession {
        id,
        name,
        avatar,
        access_token,
        web_cookie: cookie,
    };
    write_session(&path, &session)?;
    Ok(SteamAccount::from_session(&session))
}

async fn refresh_profile_if_needed(path: &Path) -> Result<Option<SteamSession>, String> {
    let Some(mut session) = read_session(path)? else {
        return Ok(None);
    };
    if session.access_token.is_empty()
        || session.web_cookie.is_empty()
        || (!session.avatar.is_empty()
            && !session.name.is_empty()
            && !session.name.starts_with("Steam user"))
    {
        return Ok(Some(session));
    }
    let id = session.id.clone();
    let cookie = session.web_cookie.clone();
    let profile = tauri::async_runtime::spawn_blocking(move || fetch_profile_xml(&id, &cookie))
        .await
        .ok()
        .flatten();
    if let Some((name, avatar)) = profile {
        session.name = name;
        session.avatar = avatar;
        write_session(path, &session)?;
    }
    Ok(Some(session))
}

#[tauri::command]
pub async fn steam_account(app: tauri::AppHandle) -> Result<Option<SteamAccount>, String> {
    match refresh_profile_if_needed(&session_path(&app)?).await? {
        Some(session) if !session.id.is_empty() && !session.access_token.is_empty() => {
            Ok(Some(SteamAccount::from_session(&session)))
        }
        _ => Ok(None),
    }
}

#[tauri::command]
pub async fn steam_login(app: tauri::AppHandle) -> Result<SteamAccount, String> {
    let path = session_path(&app)?;
    tauri::async_runtime::spawn_blocking(move || login_blocking(app, path))
        .await
        .map_err(|e| format!("Could not log in to Steam: {e}"))?
}

#[tauri::command]
pub async fn steam_games_cached(app: tauri::AppHandle) -> Result<Vec<SteamGame>, String> {
    let Some(session) = read_session(&session_path(&app)?)? else {
        return Ok(Vec::new());
    };
    if session.id.is_empty() {
        return Ok(Vec::new());
    }
    Ok(cached_games(&cache_path(&app)?, &session.id))
}

#[tauri::command]
pub async fn steam_games(app: tauri::AppHandle) -> Result<Vec<SteamGame>, String> {
    let session = read_session(&session_path(&app)?)?.ok_or("Log in to Steam first.")?;
    if session.id.is_empty() || session.access_token.is_empty() {
        return Err("Log in to Steam first.".into());
    }
    let cache_file = cache_path(&app)?;
    tauri::async_runtime::spawn_blocking(move || {
        let family_handle = {
            let token = session.access_token.clone();
            let id = session.id.clone();
            std::thread::spawn(move || fetch_family_games(&token, &id))
        };
        let owned = fetch_owned_games(&session.access_token, &session.id)?;
        let client = fetch_client_apps(&session.access_token);
        let family = family_handle.join().ok().flatten();
        let mut games = owned;
        if let Some(client) = client {
            games = merge_steam_games(games, client);
        }
        if let Some(family) = family {
            games = merge_steam_games(games, family);
        }
        let _ = store_games_cache(&cache_file, &session.id, &games);
        Ok(games)
    })
    .await
    .map_err(|e| format!("Could not load Steam games: {e}"))?
}

#[tauri::command]
pub async fn steam_game_details(
    app: tauri::AppHandle,
    appid: u32,
) -> Result<SteamDetails, String> {
    let session = read_session(&session_path(&app)?)?.unwrap_or_default();
    let cache_file = cache_path(&app)?;
    tauri::async_runtime::spawn_blocking(move || {
        if let Some(details) = cached_details(&cache_file, &session.id, appid, Some(DETAILS_MAX_AGE)) {
            return Ok(details);
        }
        let local_logo = local_library_logo(appid);
        let remote_logo = if local_logo.is_some() {
            None
        } else {
            Some(std::thread::spawn(move || fetch_steamcmd_logo(appid)))
        };
        let mut details = match fetch_store_details(appid) {
            Ok(details) => details,
            Err(error) => {
                return match cached_details(&cache_file, &session.id, appid, None) {
                    Some(cached) => Ok(cached),
                    None => Err(error),
                }
            }
        };
        if details
            .logo
            .as_deref()
            .map_or(true, |logo| is_plain_logo(appid, logo))
        {
            let hashed = local_logo.or_else(|| {
                remote_logo
                    .and_then(|handle| handle.join().ok())
                    .flatten()
            });
            if let Some(logo) = hashed {
                details.logo = Some(logo);
            }
        }
        if details.achievement_total.is_some() {
            details.achievements = fetch_unlocked_achievements(
                &session.id,
                &session.web_cookie,
                appid,
            )
            .and_then(|unlocked| {
                details
                    .achievement_total
                    .map(|total| [unlocked.min(total), total])
            });
        }
        let _ = store_details_cache(&cache_file, &session.id, appid, &details);
        Ok(details)
    })
    .await
    .map_err(|e| format!("Could not load game details: {e}"))?
}

#[tauri::command]
pub async fn steam_logout(app: tauri::AppHandle) -> Result<(), String> {
    let path = session_path(&app)?;
    match fs::remove_file(&path) {
        Ok(()) => {}
        Err(e) if e.kind() == ErrorKind::NotFound => {}
        Err(e) => return Err(format!("Could not log out of Steam: {e}")),
    }
    if let Ok(cache) = cache_path(&app) {
        let _ = fs::remove_file(cache);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn profile_xml() {
        let xml = r#"<?xml version="1.0"?><profile>
            <steamID64>76561198028186734</steamID64>
            <steamID><![CDATA[ThisIsTino]]></steamID>
            <avatarFull><![CDATA[https://avatars.example/avatar_full.jpg]]></avatarFull>
            <privacyState>public</privacyState>
        </profile>"#;
        assert_eq!(tag_value(xml, "steamID").as_deref(), Some("ThisIsTino"));
        assert_eq!(
            tag_value(xml, "avatarFull").as_deref(),
            Some("https://avatars.example/avatar_full.jpg")
        );
        assert_eq!(tag_value(xml, "missing"), None);
    }

    #[test]
    fn login_cookie() {
        let cookie = "76561198028186734%7C%7CeyJhbGciOiJIUzI1NiJ9.payload.sig";
        assert_eq!(
            steam_credentials(cookie),
            Some((
                "76561198028186734".to_string(),
                "eyJhbGciOiJIUzI1NiJ9.payload.sig".to_string()
            ))
        );
        assert_eq!(
            steam_credentials("76561198028186734||plain"),
            Some(("76561198028186734".to_string(), "plain".to_string()))
        );
        assert_eq!(steam_credentials("garbage"), None);
        assert_eq!(steam_credentials("123||token"), None);
        assert_eq!(steam_credentials("76561198028186734||"), None);
    }

    #[test]
    fn token_login() {
        let url = owned_games_url("a.b-c_d", "76561198028186734");
        assert!(url.contains("access_token=a.b-c_d"));
        assert!(url.contains("steamid=76561198028186734"));
        assert!(url.contains("include_appinfo=true"));
        assert!(!url.contains("key="));
    }

    #[test]
    fn owned_games() {
        let body = r#"{"response":{"game_count":2,"games":[
            {"appid":620,"name":"Portal 2","playtime_forever":93,"img_icon_url":"abc123","rtime_last_played":1700000000},
            {"appid":730,"name":"Counter-Strike 2","playtime_forever":0},
            {"appid":999,"playtime_forever":5}
        ]}}"#;
        let games = parse_owned_games(body).unwrap();
        assert_eq!(games.len(), 2);
        assert_eq!(games[0].appid, 730);
        assert_eq!(
            games[0].cover,
            "https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/730/library_600x900.jpg"
        );
        assert_eq!(games[0].icon, None);
        assert_eq!(games[0].last_played_at, None);
        assert_eq!(games[1].playtime_minutes, 93);
        assert_eq!(
            games[1].icon.as_deref(),
            Some("https://media.steampowered.com/steamcommunity/public/images/apps/620/abc123.jpg")
        );
        assert_eq!(games[1].last_played_at, Some(1700000000));
        assert_eq!(
            parse_owned_games(r#"{"response":{"games":[]}}"#)
                .unwrap()
                .len(),
            0
        );
        assert_eq!(
            parse_owned_games(r#"{"response":{"game_count":0}}"#)
                .unwrap()
                .len(),
            0
        );
        assert!(parse_owned_games(r#"{"response":{}}"#).is_err());
        assert!(parse_owned_games("not json").is_err());
    }

    #[test]
    fn store_details() {
        let body = r#"{"620":{"success":true,"data":{
            "short_description":"The &quot;Perpetual Testing&quot; <b>Initiative</b> &amp; more",
            "genres":[{"id":"1","description":"Action"},{"id":"25","description":"Adventure"}],
            "achievements":{"total":51}
        }}}"#;
        let details = parse_store_details(620, body).unwrap();
        assert_eq!(details.description, "The \"Perpetual Testing\" Initiative & more");
        assert_eq!(details.genres, vec!["Action", "Adventure"]);
        assert_eq!(details.achievement_total, Some(51));
        assert_eq!(
            details.background.as_deref(),
            Some("https://shared.akamai.steamstatic.com/store_item_assets/steam/apps/620/library_hero.jpg")
        );
        assert_eq!(
            details.logo.as_deref(),
            Some("https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/620/logo.png")
        );
        assert_eq!(details.achievements, None);
        assert!(parse_store_details(620, r#"{"620":{"success":false}}"#).is_err());
        assert!(parse_store_details(620, "not json").is_err());
    }

    #[test]
    fn store_logo() {
        let body = r#"{"1808500":{"success":true,"data":{
            "short_description":"ARC Raiders",
            "library_assets_full":{"library_logo":{
                "image":{"english":"fba0705a67bb6e1a51bdb1d87102a3be18d024c0/logo.png"},
                "image2x":{"english":"fba0705a67bb6e1a51bdb1d87102a3be18d024c0/logo_2x.png"}
            }}
        }}}"#;
        let details = parse_store_details(1808500, body).unwrap();
        assert_eq!(
            details.logo.as_deref(),
            Some("https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/1808500/fba0705a67bb6e1a51bdb1d87102a3be18d024c0/logo.png")
        );
        let steamcmd = r#"{"data":{"1808500":{"common":{"library_assets_full":{"library_logo":{
            "image":{"english":"fba0705a67bb6e1a51bdb1d87102a3be18d024c0/logo.png"}
        }}}}}}"#;
        assert_eq!(
            parse_steamcmd_logo(1808500, steamcmd).as_deref(),
            Some("https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/1808500/fba0705a67bb6e1a51bdb1d87102a3be18d024c0/logo.png")
        );
        assert!(parse_steamcmd_logo(1808500, "not json").is_none());
        assert!(store_item_logo_url(1808500, "../logo.png").is_none());
        assert!(store_item_logo_url(1808500, "https://evil.example/logo.png").is_none());
    }

    #[test]
    fn local_logo() {
        let dir = tempfile::tempdir().unwrap();
        let hash = "fba0705a67bb6e1a51bdb1d87102a3be18d024c0";
        let logo_dir = dir
            .path()
            .join("appcache")
            .join("librarycache")
            .join("1808500")
            .join(hash);
        fs::create_dir_all(&logo_dir).unwrap();
        fs::write(logo_dir.join("logo.png"), b"png").unwrap();
        fs::create_dir_all(
            dir.path()
                .join("appcache")
                .join("librarycache")
                .join("1808500")
                .join("not-a-hash"),
        )
        .unwrap();
        assert_eq!(
            local_library_logo_in(dir.path(), 1808500).as_deref(),
            Some("https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/1808500/fba0705a67bb6e1a51bdb1d87102a3be18d024c0/logo.png")
        );
        assert_eq!(local_library_logo_in(dir.path(), 620), None);
    }

    #[test]
    fn family_games() {
        assert_eq!(
            parse_family_group(r#"{"response":{"family_groupid":"123456","is_not_member_of_any_group":false}}"#),
            Some("123456".to_string())
        );
        assert_eq!(
            parse_family_group(r#"{"response":{"family_groupid":"0","is_not_member_of_any_group":true}}"#),
            None
        );
        let family_body = r#"{"response":{"apps":[
            {"appid":620,"name":"Portal 2","owner_steamids":["76561198028186734"],"exclude_reason":2,"rt_playtime":0},
            {"appid":730,"name":"Counter-Strike 2","owner_steamids":["76561198000000000"],"exclude_reason":0,"rt_playtime":12,"rt_last_played":1700000000,"img_icon_hash":"hash730"},
            {"appid":440,"name":"Team Fortress 2","owner_steamids":["76561198000000000"],"exclude_reason":1,"rt_playtime":42},
            {"appid":999,"name":"","owner_steamids":["76561198000000000"],"exclude_reason":0}
        ]}}"#;
        let family = parse_family_games(family_body, "76561198028186734").unwrap();
        assert_eq!(family.len(), 2);
        assert_eq!(family[0].appid, 620);
        assert_eq!(family[1].appid, 730);
        assert_eq!(family[1].playtime_minutes, 12);
        assert_eq!(family[1].last_played_at, Some(1700000000));
        assert_eq!(
            family[1].icon.as_deref(),
            Some("https://media.steampowered.com/steamcommunity/public/images/apps/730/hash730.jpg")
        );
        let client = parse_client_app_list(
            r#"{"response":{"apps":[{"appid":620,"app":"Portal 2"},{"appid":400,"app":"Portal"}]}}"#,
        );
        assert_eq!(client.len(), 2);
        let owned = parse_owned_games(
            r#"{"response":{"game_count":1,"games":[{"appid":620,"name":"Portal 2","playtime_forever":93}]}}"#,
        )
        .unwrap();
        let merged = merge_steam_games(merge_steam_games(owned, client), family);
        let ids: Vec<u32> = merged.iter().map(|game| game.appid).collect();
        assert_eq!(ids, vec![730, 400, 620]);
        let portal = merged.iter().find(|game| game.appid == 620).unwrap();
        assert_eq!(portal.playtime_minutes, 93);
        assert!(merged.iter().all(|game| game.appid != 440));
        assert!(family_library_url("tok", "123", "456").contains("family_groupid=456"));
        assert!(family_library_url("tok", "123", "456").contains("include_own=true"));
        assert!(client_app_list_url("tok").contains("fields=games"));
    }

    #[test]
    fn achievements_page() {
        fn page(steam_id: &str, achievements: &str) -> String {
            let query_data = format!(
                r#"{{"queries":[{{"queryKey":["achievements",620,"user_achievements","76561198028186734"],"state":{{"data":{{"achievements":{achievements}}}}}}}]}}"#
            );
            let root = serde_json::json!({
                "loaderData": [serde_json::json!({"steamid": steam_id}).to_string()],
                "renderContext": {"queryData": query_data}
            });
            format!(
                "<html><head><script type=\"application/json\" id=\"valve-ssr-data\">{root}</script></head></html>"
            )
        }
        assert_eq!(
            parse_unlocked_achievements(&page("76561198028186734", r#"{"1":true,"2":{"achieved":true},"3":false}"#)),
            Some(2)
        );
        assert_eq!(
            parse_unlocked_achievements(&page("76561198028186734", "{}")),
            Some(0)
        );
        assert_eq!(parse_unlocked_achievements(&page("0", "{}")), None);
        assert_eq!(
            parse_unlocked_achievements(&page("76561198028186734", r#"[{"achieved":true},{"achieved":false}]"#)),
            Some(1)
        );
        assert_eq!(parse_unlocked_achievements("<html></html>"), None);
    }

    #[test]
    fn steam_session() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("steam.json");
        assert!(read_session(&path).unwrap().is_none());
        let session = SteamSession {
            id: "76561198028186734".into(),
            name: "ThisIsTino".into(),
            avatar: "https://avatars.example/a.jpg".into(),
            access_token: "token".into(),
            web_cookie: "76561198028186734%7C%7Ctoken".into(),
        };
        write_session(&path, &session).unwrap();
        let saved = read_session(&path).unwrap().unwrap();
        let account = SteamAccount::from_session(&saved);
        assert_eq!(account.name, "ThisIsTino");
        assert_eq!(saved.access_token, "token");
        fs::remove_file(&path).unwrap();
        assert!(read_session(&path).unwrap().is_none());
    }

    #[test]
    fn steam_cache() {
        let dir = tempfile::tempdir().unwrap();
        let cache_path = dir.path().join("steam-cache.json");
        let game = SteamGame {
            appid: 620,
            name: "Portal 2".into(),
            playtime_minutes: 93,
            cover: "cover".into(),
            wide: "wide".into(),
            icon: Some("icon".into()),
            last_played_at: Some(1700000000),
        };
        assert!(cached_games(&cache_path, "account-a").is_empty());
        store_games_cache(&cache_path, "account-a", std::slice::from_ref(&game)).unwrap();
        assert_eq!(cached_games(&cache_path, "account-a"), vec![game.clone()]);
        assert!(cached_games(&cache_path, "account-b").is_empty());

        let session_cache = SteamCache {
            version: CACHE_VERSION,
            account_id: "account-a".into(),
            games: vec![game.clone()],
            details: std::collections::HashMap::new(),
        };
        write_cache(&cache_path, &session_cache).unwrap();
        assert_eq!(cached_games(&cache_path, "account-a").len(), 1);

        let details = SteamDetails {
            description: "A puzzle game".into(),
            genres: vec!["Puzzle".into()],
            background: Some("bg".into()),
            logo: Some("logo".into()),
            achievement_total: Some(51),
            achievements: Some([18, 51]),
        };
        store_details_cache(&cache_path, "account-a", 620, &details).unwrap();
        assert_eq!(
            cached_details(&cache_path, "account-a", 620, Some(DETAILS_MAX_AGE)),
            Some(details.clone())
        );
        assert_eq!(
            cached_details(&cache_path, "account-b", 620, Some(DETAILS_MAX_AGE)),
            None
        );
        assert_eq!(
            cached_details(&cache_path, "account-a", 620, None),
            Some(details.clone())
        );

        let mut stale = read_cache(&cache_path).unwrap();
        stale.details.get_mut("620").unwrap().fetched_at = 1;
        write_cache(&cache_path, &stale).unwrap();
        assert_eq!(
            cached_details(&cache_path, "account-a", 620, Some(DETAILS_MAX_AGE)),
            None
        );
        assert_eq!(
            cached_details(&cache_path, "account-a", 620, None),
            Some(details)
        );

        let mut old_version = read_cache(&cache_path).unwrap();
        old_version.version = CACHE_VERSION + 1;
        write_cache(&cache_path, &old_version).unwrap();
        assert!(cached_games(&cache_path, "account-a").is_empty());
    }
}
