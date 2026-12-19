import { url } from '@kit.ArkTS';
import { rcp } from '@kit.RemoteCommunicationKit';
import { sonicoreString } from '../SonicoreStrings';

export interface SonicoreSession {
  token: string;
  refresh_token: string;
  session_token: string;
  user_id: string;
  username: string;
  role: string;
}

interface SonicoreMediaRenewal {
  session_token?: string;
}

export interface SonicoreProfile {
  id: string;
  username: string;
  email: string;
  role: string;
  avatar_format: string;
}

export interface SonicoreTrackArtist {
  name?: string;
  role?: string;
  artist?: SonicoreArtistName;
}

interface SonicoreArtistName {
  name?: string;
}

export interface SonicoreTrackAlbum {
  title?: string;
}

export interface SonicoreTrack {
  id: string;
  title: string;
  duration: number;
  artists?: SonicoreTrackArtist[];
  artist?: string;
  album?: string;
  albums?: SonicoreTrackAlbum[] | null;
  cover_image_id?: string | null;
  item_id?: string;
  track_id?: string;
  historyId?: string;
}

interface SonicoreFavoriteStatus {
  favorites: Record<string, boolean>;
}

export interface SonicoreQueuePayload {
  track_ids: string[];
  queue_idx: number;
  shuffle_order: number[];
  shuffle_idx: number;
  mode: string;
}

export interface SonicoreQueueResponse {
  revision: number;
  tracks: SonicoreTrack[];
  queue_idx?: number;
  shuffle_order?: number[] | null;
  shuffle_idx?: number;
  mode?: string;
}

interface SonicoreQueueSaveResponse {
  status: string;
  revision: number;
}

export interface SonicoreQueueWriteResult {
  revision: number;
  conflict: boolean;
  remote?: SonicoreQueueResponse;
}
export interface SonicoreTrackPage {
  items: SonicoreTrack[];
  total: number;
}

export interface SonicoreCollection {
  id: string;
  name?: string;
  title?: string;
  track_count?: number;
  track_ids?: string[] | null;
  cover_image_id?: string | null;
  artist?: SonicoreTrackArtist;
  albums?: SonicoreTrackAlbum[] | null;
  year?: number;
}

export interface SonicoreCollectionPage {
  items: SonicoreCollection[] | null;
  total: number;
}

export interface SonicoreCatalogSearch {
  albums: SonicoreCollection[] | null;
  artists: SonicoreCollection[] | null;
}

export interface SonicoreAlbumInfo {
  title: string;
  artist: string;
  year: number;
  cover_image_id?: string | null;
}

export interface SonicoreArtistInfo {
  name: string;
  country?: string;
  roles?: string[];
  cover_image_id?: string | null;
}

interface SonicoreTrackDetailPage {
  tracks: SonicoreTrack[] | null;
  total: number;
  album?: SonicoreAlbumInfo | null;
  artist?: SonicoreArtistInfo | null;
}

export interface SonicoreCollectionDetail extends SonicoreTrackPage {
  album?: SonicoreAlbumInfo | null;
  artist?: SonicoreArtistInfo | null;
}

export class SonicoreUnauthorizedError extends Error {}
export class SonicoreAdministratorRequiredError extends Error {}

interface SonicoreErrorBody {
  code?: number;
}

interface SonicoreHealthResponse {
  status: string;
  database: string;
  version: string;
}

interface SonicoreLoginBody {
  username: string;
  password: string;
}

interface SonicoreResponse {
  status: number;
  payload: string;
  bytes?: ArrayBuffer;
}

function parseResponse<T>(payload: string): T {
  try {
    const parsed: T = JSON.parse(payload);
    return parsed;
  } catch (_) {
    throw new Error(sonicoreString($r('app.string.err_response')));
  }
}

function hasText(text: string): boolean {
  return typeof text === 'string' && text.length > 0;
}

export function normalizeSonicoreUrl(input: string): string {
  const address: string = input.trim();
  if (!/^https?:\/\/[^/]/i.test(address) || /[\s\\?#]/.test(address) || /^https?:\/\/[^/]*@/i.test(address)) {
    throw new Error(sonicoreString($r('app.string.err_address_full')));
  }
  let parsed: url.URL;
  try {
    parsed = url.URL.parseURL(address);
  } catch (_) {
    throw new Error(sonicoreString($r('app.string.err_address')));
  }
  if (!parsed.hostname || parsed.username || parsed.password) {
    throw new Error(sonicoreString($r('app.string.err_address')));
  }
  const prefix: string = parsed.pathname.replace(/\/+$/, '').replace(/\/api$/, '');
  return parsed.origin + prefix;
}

export class SonicoreClient {
  static async renewMediaSession(address: string, auth: SonicoreSession): Promise<string> {
    const body: SonicoreMediaRenewal = { session_token: auth.session_token };
    const response = await SonicoreClient.request<SonicoreMediaRenewal>(address, auth.token, 'user/me',
      JSON.stringify(body));
    return response?.session_token ?? '';
  }

  static async getProfile(address: string, token: string): Promise<SonicoreProfile> {
    return SonicoreClient.request<SonicoreProfile>(address, token, 'user/me');
  }

  static async getAvatar(address: string, token: string): Promise<ArrayBuffer | undefined> {
    const response = await SonicoreClient.send(`${address}/api/user/avatar`, 'GET', undefined, token, true);
    if (response.status === 401) {
      throw new SonicoreUnauthorizedError(sonicoreString($r('app.string.err_expired')));
    }
    return response.status === 200 ? response.bytes : undefined;
  }

  static async uploadAvatar(address: string, token: string, bytes: ArrayBuffer): Promise<void> {
    const response = await SonicoreClient.send(`${address}/api/user/avatar`, 'PUT', bytes, token);
    if (response.status === 401) {
      throw new SonicoreUnauthorizedError(sonicoreString($r('app.string.err_expired')));
    }
    if (response.status !== 200) {
      throw new Error(sonicoreString($r('app.string.err_request_http'), response.status));
    }
  }

  static async getQueue(address: string, token: string): Promise<SonicoreQueueResponse> {
    const result = await SonicoreClient.request<SonicoreQueueResponse>(address, token, 'user/queue');
    return SonicoreClient.validateQueue(result);
  }

  private static validateQueue(result: SonicoreQueueResponse): SonicoreQueueResponse {
    if (!result || !Number.isSafeInteger(result.revision) || result.revision < 0 ||
      !Array.isArray(result.tracks) || result.tracks.some((track: SonicoreTrack): boolean =>
        !track || !hasText(track.id) || typeof track.title !== 'string')) {
      throw new Error(sonicoreString($r('app.string.err_response')));
    }
    return result;
  }

  static async saveQueue(address: string, token: string, queue: SonicoreQueuePayload,
    revision: number): Promise<SonicoreQueueWriteResult> {
    const response = await SonicoreClient.send(`${address}/api/user/queue`, 'PUT', JSON.stringify(queue),
      token, false, revision);
    if (response.status === 401) {
      throw new SonicoreUnauthorizedError(sonicoreString($r('app.string.err_expired')));
    }
    if (response.status === 412) {
      try {
        const remote = SonicoreClient.validateQueue(parseResponse<SonicoreQueueResponse>(response.payload));
        return { revision, conflict: true, remote };
      } catch (_) {
        return { revision, conflict: true };
      }
    }
    if (response.status !== 200) {
      throw new Error(sonicoreString($r('app.string.err_request_http'), response.status));
    }
    const result = parseResponse<SonicoreQueueSaveResponse>(response.payload);
    if (result?.status !== 'saved' || !Number.isSafeInteger(result.revision) || result.revision <= revision) {
      throw new Error(sonicoreString($r('app.string.err_response')));
    }
    return { revision: result.revision, conflict: false };
  }

  static async isFavorite(address: string, token: string, id: string): Promise<boolean> {
    return (await SonicoreClient.checkFavorites(address, token, [id])).get(id) === true;
  }

  static async checkFavorites(address: string, token: string, ids: string[]): Promise<Map<string, boolean>> {
    const result = await SonicoreClient.request<SonicoreFavoriteStatus>(address, token, 'user/favorites/check',
      JSON.stringify({ ids }));
    const statuses = new Map<string, boolean>();
    for (const id of ids) {
      statuses.set(id, result.favorites[id] === true);
    }
    return statuses;
  }

  static async setFavorite(address: string, token: string, id: string, favorite: boolean): Promise<void> {
    await SonicoreClient.setFavorites(address, token, [id], favorite);
  }

  static async setFavorites(address: string, token: string, ids: string[], favorite: boolean): Promise<void> {
    await SonicoreClient.request<Object>(address, token, `user/favorites/${favorite ? 'add' : 'remove'}`,
      JSON.stringify({ item_type: 'track', item_ids: ids }));
  }

  static async listTracks(address: string, token: string, path: string): Promise<SonicoreTrackPage> {
    const result = await SonicoreClient.request<SonicoreTrackPage>(address, token, path);
    return SonicoreClient.normalizeTrackPage(result?.items, result?.total, path.startsWith('user/history/list?'));
  }

  static async removeHistory(address: string, token: string, ids: string[]): Promise<void> {
    const result = await SonicoreClient.request<SonicoreQueueSaveResponse>(address, token, 'user/history/remove',
      JSON.stringify({ ids }), 'POST');
    if (result?.status !== 'deleted') { throw new Error(sonicoreString($r('app.string.err_remove_history'))); }
  }

  static async removePlaylistTracks(address: string, token: string, playlistId: string, ids: string[]): Promise<void> {
    const result = await SonicoreClient.request<SonicoreQueueSaveResponse>(address, token,
      `user/playlists/${encodeURIComponent(playlistId)}/tracks/remove`, JSON.stringify({ track_ids: ids }));
    if (result?.status !== 'removed') { throw new Error(sonicoreString($r('app.string.err_remove_playlist_tracks'))); }
  }

  static async deletePlaylist(address: string, token: string, playlistId: string): Promise<void> {
    const result = await SonicoreClient.request<SonicoreQueueSaveResponse>(address, token,
      `user/playlists/${encodeURIComponent(playlistId)}`, undefined, 'DELETE');
    if (result?.status !== 'deleted') { throw new Error(sonicoreString($r('app.string.err_delete_playlist'))); }
  }

  static async collectionTracks(address: string, token: string, path: string): Promise<SonicoreCollectionDetail> {
    const result = await SonicoreClient.request<SonicoreTrackDetailPage>(address, token, path);
    const tracks = SonicoreClient.normalizeTrackPage(result?.tracks, result?.total);
    return { items: tracks.items, total: tracks.total, album: result.album, artist: result.artist };
  }

  private static normalizeTrackPage(rows: SonicoreTrack[] | null | undefined,
    total: number | undefined, history: boolean = false): SonicoreTrackPage {
    if (total === undefined || !Number.isSafeInteger(total) || total < 0) {
      throw new Error(sonicoreString($r('app.string.err_track_format')));
    }
    const items = (rows ?? []).filter((track: SonicoreTrack): boolean => !!track &&
      hasText(track.track_id ?? track.item_id ?? track.id) && typeof track.title === 'string');
    return { items: items.map((track: SonicoreTrack): SonicoreTrack => ({
      id: track.track_id ?? track.item_id ?? track.id, title: track.title, duration: track.duration,
      artists: track.artists, album: track.album, albums: track.albums, cover_image_id: track.cover_image_id,
      historyId: history ? track.id : undefined
    })), total: total };
  }

  static async request<T>(address: string, token: string, path: string, body?: string,
    method: rcp.HttpMethod = body === undefined ? 'GET' : 'POST'): Promise<T> {
    const response = await SonicoreClient.send(`${address}/api/${path}`, method, body, token);
    if (response.status === 401) {
      throw new SonicoreUnauthorizedError(sonicoreString($r('app.string.err_expired')));
    }
    if (response.status === 403) {
      let code: number | undefined;
      try {
        code = parseResponse<SonicoreErrorBody>(response.payload)?.code;
      } catch (_) {
        code = undefined;
      }
      if (code === 812) {
        throw new SonicoreAdministratorRequiredError(sonicoreString($r('app.string.admin_required')));
      }
    }
    if (response.status < 200 || response.status >= 300) {
      throw new Error(sonicoreString($r('app.string.err_request_http'), response.status));
    }
    return parseResponse<T>(response.payload);
  }

  static async refresh(address: string, credential: string): Promise<SonicoreSession> {
    const response = await SonicoreClient.send(`${address}/api/auth/refresh`, 'POST',
      JSON.stringify({ refresh_token: credential }));
    if (response.status === 401) {
      throw new SonicoreUnauthorizedError(sonicoreString($r('app.string.err_expired_login')));
    }
    if (response.status !== 200) {
      throw new Error(sonicoreString($r('app.string.err_restore_http'), response.status));
    }
    return SonicoreClient.parseAuth(response.payload);
  }

  static async revoke(address: string, credential: string): Promise<void> {
    await SonicoreClient.send(`${address}/api/auth/logout`, 'POST', JSON.stringify({ refresh_token: credential }));
  }

  static async checkServer(address: string): Promise<void> {
    const response: SonicoreResponse = await SonicoreClient.send(`${address}/api/health`, 'GET');
    if (response.status !== 200) {
      throw new Error(sonicoreString($r('app.string.err_connect_http'), response.status));
    }
    const health: SonicoreHealthResponse = parseResponse<SonicoreHealthResponse>(response.payload);
    if (!health || !hasText(health.version) || !hasText(health.database)) {
      throw new Error(sonicoreString($r('app.string.err_service_status')));
    }
    if (health.status !== 'ok' || health.database !== 'up') {
      throw new Error(sonicoreString($r('app.string.err_service_unavailable')));
    }
  }

  static async signIn(address: string, username: string, password: string): Promise<SonicoreSession> {
    const body: SonicoreLoginBody = { username: username, password: password };
    const response: SonicoreResponse = await SonicoreClient.send(`${address}/api/auth/login`, 'POST',
      JSON.stringify(body));
    if (response.status === 400 || response.status === 401) {
      throw new Error(sonicoreString($r('app.string.err_credentials')));
    }
    if (response.status === 429) {
      throw new Error(sonicoreString($r('app.string.err_login_rate')));
    }
    if (response.status !== 200) {
      throw new Error(sonicoreString($r('app.string.err_login_http'), response.status));
    }
    return SonicoreClient.parseAuth(response.payload);
  }

  private static parseAuth(payload: string): SonicoreSession {
    const auth: SonicoreSession = parseResponse<SonicoreSession>(payload);
    if (!auth || !hasText(auth.token) || !hasText(auth.refresh_token) || !hasText(auth.session_token) ||
      !hasText(auth.user_id) || !hasText(auth.username) || !hasText(auth.role)) {
      throw new Error(sonicoreString($r('app.string.err_session')));
    }
    return auth;
  }

  private static async send(endpoint: string, method: rcp.HttpMethod, content?: string | ArrayBuffer,
    token?: string, binary: boolean = false, revision?: number): Promise<SonicoreResponse> {
    const session: rcp.Session = rcp.createSession({
      requestConfiguration: { transfer: { autoRedirect: false, timeout: { connectMs: 8000, transferMs: 15000 } } }
    });
    try {
      const headers: rcp.RequestHeaders = token ? {
        'Accept': binary ? 'image/*' : 'application/json',
        'Content-Type': content instanceof ArrayBuffer ? 'application/octet-stream' : 'application/json',
        'User-Agent': 'Sonicore-HarmonyOS/1.0',
        'Authorization': `Bearer ${token}`
      } : {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'User-Agent': 'Sonicore-HarmonyOS/1.0'
      };
      if (revision !== undefined) { headers['If-Match'] = `"${revision}"`; }
      const request: rcp.Request = new rcp.Request(endpoint, method, headers, content);
      const response: rcp.Response = await session.fetch(request);
      if (binary) {
        return { status: response.statusCode, payload: '', bytes: response.body };
      }
      return { status: response.statusCode, payload: response.toString() ?? '' };
    } catch (_) {
      throw new Error(sonicoreString($r('app.string.err_network')));
    } finally {
      session.close();
    }
  }
}
