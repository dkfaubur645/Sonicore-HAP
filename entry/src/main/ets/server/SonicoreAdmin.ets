import { SonicoreAdministratorRequiredError, SonicoreClient, SonicoreSession } from './SonicoreClient';
import { isSelectedSonicoreAccount, matchesSonicoreAccount, withSonicoreSession } from './SonicoreSessions';
import { sonicoreString } from '../SonicoreStrings';

export function isSonicoreAdmin(role?: string): boolean {
  return role === 'admin' || role === 'super_admin';
}

export class SonicoreAdminAccountError extends Error {}

export class SonicoreAdminItem {
  label: string;
  detail: string;

  constructor(label: string, detail: string) {
    this.label = label;
    this.detail = detail;
  }
}

export interface SonicoreAdminSystemBody {
  allow_registration?: boolean;
  log?: SonicoreAdminLog;
  subsonic?: SonicoreAdminSubsonic;
  plugins?: SonicoreAdminPluginStatus;
}
interface SonicoreAdminLog { level: string; }
interface SonicoreAdminSubsonic { jukebox_id: string; }
interface SonicoreAdminPluginStatus { github_token_set: boolean; github_token_error: boolean; }
interface SonicoreAdminSystem { system: SonicoreAdminSystemBody; }
interface SonicoreAdminPluginUpdate { github_token?: string; github_token_clear?: boolean; }
export interface SonicoreAdminSystemUpdate {
  allow_registration?: boolean;
  log?: SonicoreAdminLog;
  subsonic?: SonicoreAdminSubsonic;
  plugins?: SonicoreAdminPluginUpdate;
}
interface SonicoreAdminSystemPatch { system: SonicoreAdminSystemUpdate; }
export interface SonicoreAdminWarning { severity: string; message: string; path?: string; library_id?: string; }
export interface SonicoreAdminJukebox { id: string; name: string; device_name?: string; }
interface SonicoreAdminJukeboxList { jukeboxes?: SonicoreAdminJukebox[]; }
export interface SonicoreAdminLibrary {
  id: string;
  name: string;
  owner_id: string;
  path?: string;
  track_count: number;
  last_scan_errors: number;
  can_scan: boolean;
}
export interface SonicoreAdminScanStatus { status: string; scanned?: number; total_files?: number; errors?: number; }
export type SonicoreAdminScanMode = 'missing' | 'overwrite';
interface SonicoreAdminLibraryDraft { name: string; path: string; }
interface SonicoreAdminLibraryAction { status: string; }
export interface SonicoreAdminDirectory { name: string; path: string; }
export interface SonicoreAdminDirectories {
  current: string;
  parent: string;
  has_parent: boolean;
  dirs?: SonicoreAdminDirectory[];
}
interface SonicoreAdminDevice { id: string; name?: string; driver?: string; }
interface SonicoreAdminDevices { devices?: SonicoreAdminDevice[]; }
export interface SonicoreAdminProvider { enabled?: boolean; rate_limit?: string; api_url?: string; }
interface SonicoreAdminNetease extends SonicoreAdminProvider { cookie_set?: boolean; cookie_error?: boolean; }
export interface SonicoreAdminSourceBody { musicbrainz: SonicoreAdminProvider; netease: SonicoreAdminNetease; }
export interface SonicoreAdminSourceUpdate { musicbrainz?: SonicoreAdminProvider; netease?: SonicoreAdminProvider; }
interface SonicoreAdminSources { source: SonicoreAdminSourceBody; }
interface SonicoreAdminSourcePatch { source: SonicoreAdminSourceUpdate; }
interface SonicoreAdminEmail { enabled: boolean; smtp_host: string; smtp_port: string; tls: boolean; }
interface SonicoreAdminNotificationBody { email: SonicoreAdminEmail; }
interface SonicoreAdminNotifications { notification: SonicoreAdminNotificationBody; }
interface SonicoreAdminProxy { proxy_url?: string; use_global?: boolean; }
export interface SonicoreAdminNetworkUpdate { proxy_url?: string; github?: SonicoreAdminProxy; }
interface SonicoreAdminNetwork { network: SonicoreAdminNetworkUpdate; }
export interface SonicoreAdminNetworkBody {
  globalUrl: string;
  globalConfigured: boolean;
  githubUrl: string;
  githubConfigured: boolean;
  useGlobal: boolean;
}
interface SonicoreAdminUser { username: string; role: string; email: string; }
interface SonicoreAdminUsers { users: SonicoreAdminUser[]; }

function enabledLabel(enabled: boolean): string {
  return sonicoreString(enabled ? $r('app.string.admin_enabled') : $r('app.string.admin_disabled'));
}

function configuredLabel(configured: boolean): string {
  return sonicoreString(configured ? $r('app.string.admin_configured') : $r('app.string.admin_not_configured'));
}

export function isSonicoreAdminPublicUrl(raw: string, proxy: boolean): boolean {
  if (raw === '') { return true; }
  const scheme = proxy ? '(?:https?|socks5h?)' : 'https?';
  const endpoint = '(?:[a-z0-9.-]+|\\[[a-f0-9:.]+\\])(?::[0-9]{1,5})?';
  const path = proxy ? '/?' : '(?:/[a-z0-9._~/-]*)?';
  return new RegExp(`^${scheme}://${endpoint}${path}$`, 'i').test(raw) && raw.trim() === raw;
}

function roleLabel(role: string): string {
  switch (role) {
    case 'admin': return sonicoreString($r('app.string.admin_role_admin'));
    case 'super_admin': return sonicoreString($r('app.string.admin_role_super'));
    case 'user': return sonicoreString($r('app.string.admin_role_user'));
    default: return role;
  }
}

export function sonicoreAdminSeverityLabel(severity: string): string {
  switch (severity) {
    case 'error': return sonicoreString($r('app.string.admin_severity_error'));
    case 'warning': return sonicoreString($r('app.string.admin_severity_warning'));
    case 'info': return sonicoreString($r('app.string.admin_severity_info'));
    default: return severity;
  }
}

export class SonicoreAdminClient {
  static async run<T>(address: string, account: string, action: (token: string) => Promise<T>): Promise<T> {
    if (!isSelectedSonicoreAccount(address, account)) {
      throw new SonicoreAdminAccountError();
    }
    return withSonicoreSession<T>(address, async (auth: SonicoreSession): Promise<T> => {
      if (!matchesSonicoreAccount(account, auth)) { throw new SonicoreAdminAccountError(); }
      const profile = await SonicoreClient.getProfile(address, auth.token);
      if (typeof profile?.id !== 'string' || !profile.id ||
        (profile.role !== 'user' && !isSonicoreAdmin(profile.role))) {
        throw new Error(sonicoreString($r('app.string.admin_invalid_profile')));
      }
      if (profile.id !== auth.user_id || !isSelectedSonicoreAccount(address, account)) {
        throw new SonicoreAdminAccountError();
      }
      if (!isSonicoreAdmin(profile.role)) { throw new SonicoreAdministratorRequiredError(); }
      return action(auth.token);
    });
  }

  static async load(address: string, token: string, tab: number): Promise<SonicoreAdminItem[]> {
    switch (tab) {
      case 2: {
        const configs = await SonicoreClient.request<SonicoreAdminDevices>(address, token, 'audio/device/configs');
        const detected = await SonicoreClient.request<SonicoreAdminDevices>(address, token, 'audio/devices');
        const items: SonicoreAdminItem[] = [];
        for (const device of configs.devices ?? []) {
          items.push(new SonicoreAdminItem(device.name || device.id,
            `${configuredLabel(true)} ${device.driver ?? ''}`.trim()));
        }
        for (const device of detected.devices ?? []) {
          items.push(new SonicoreAdminItem(device.name || device.id,
            `${sonicoreString($r('app.string.admin_detected'))} ${device.driver ?? ''}`.trim()));
        }
        return items;
      }
      case 4: {
        const settings = await SonicoreClient.request<SonicoreAdminNotifications>(address, token,
          'admin/settings/notification');
        const email = settings.notification.email;
        return [new SonicoreAdminItem(sonicoreString($r('app.string.admin_email')), enabledLabel(email.enabled)),
          new SonicoreAdminItem(sonicoreString($r('app.string.admin_smtp_host')), email.smtp_host || configuredLabel(false)),
          new SonicoreAdminItem(sonicoreString($r('app.string.admin_smtp_port')),
            email.smtp_port || sonicoreString($r('app.string.admin_server_default'))),
          new SonicoreAdminItem(sonicoreString($r('app.string.admin_tls')), enabledLabel(email.tls))];
      }
      default: {
        const result = await SonicoreClient.request<SonicoreAdminUsers>(address, token, 'admin/users');
        return result.users.map<SonicoreAdminItem>((user: SonicoreAdminUser): SonicoreAdminItem =>
          new SonicoreAdminItem(user.username, roleLabel(user.role) + (user.email ? '\n' + user.email : '')));
      }
    }
  }

  static async libraries(address: string, token: string): Promise<SonicoreAdminLibrary[]> {
    return await SonicoreClient.request<SonicoreAdminLibrary[]>(address, token, 'libraries?manage=1') ?? [];
  }

  static async createLibrary(address: string, token: string, name: string, path: string): Promise<void> {
    const draft: SonicoreAdminLibraryDraft = { name, path };
    await SonicoreClient.request<SonicoreAdminLibrary>(address, token, 'libraries', JSON.stringify(draft), 'POST');
  }

  static async deleteLibrary(address: string, token: string, id: string): Promise<void> {
    await SonicoreClient.request<SonicoreAdminLibraryAction>(address, token, `libraries/${encodeURIComponent(id)}`,
      undefined, 'DELETE');
  }

  static async scanLibrary(address: string, token: string, id: string, mode: SonicoreAdminScanMode): Promise<void> {
    await SonicoreClient.request<SonicoreAdminLibraryAction>(address, token,
      `libraries/${encodeURIComponent(id)}/scan?mode=${mode}`, undefined, 'POST');
  }

  static async libraryScanStatus(address: string, token: string, id: string): Promise<SonicoreAdminScanStatus> {
    return SonicoreClient.request<SonicoreAdminScanStatus>(address, token,
      `libraries/${encodeURIComponent(id)}/scan/status`);
  }

  static async libraryDirectories(address: string, token: string, path: string): Promise<SonicoreAdminDirectories> {
    return SonicoreClient.request<SonicoreAdminDirectories>(address, token, `admin/dirs?path=${encodeURIComponent(path)}`);
  }

  static async systemSettings(address: string, token: string): Promise<SonicoreAdminSystemBody> {
    const result = await SonicoreClient.request<SonicoreAdminSystem>(address, token, 'admin/settings/system');
    return result.system;
  }

  static async sourceSettings(address: string, token: string,
    update?: SonicoreAdminSourceUpdate): Promise<SonicoreAdminSourceBody> {
    const mb = update?.musicbrainz;
    const ne = update?.netease;
    const apiUrl = mb?.api_url;
    if (!address.startsWith('https://') || !isSonicoreAdminPublicUrl(apiUrl ?? '', false)) { throw new Error(); }
    const patch: SonicoreAdminSourcePatch = { source: {
      musicbrainz: mb ? { enabled: mb.enabled, rate_limit: mb.rate_limit, api_url: apiUrl } : undefined,
      netease: ne ? { enabled: ne.enabled, rate_limit: ne.rate_limit } : undefined
    } };
    const result = await SonicoreClient.request<SonicoreAdminSources>(address, token, 'admin/settings/source',
      update ? JSON.stringify(patch) : undefined, update ? 'PUT' : 'GET');
    const musicbrainz = result.source.musicbrainz;
    const netease = result.source.netease;
    const storedUrl = musicbrainz.api_url ?? '';
    return {
      musicbrainz: { enabled: musicbrainz.enabled, rate_limit: musicbrainz.rate_limit,
        api_url: isSonicoreAdminPublicUrl(storedUrl, false) ? storedUrl : undefined },
      netease: { enabled: netease.enabled, rate_limit: netease.rate_limit,
        cookie_set: netease.cookie_set, cookie_error: netease.cookie_error }
    };
  }

  static async networkSettings(address: string, token: string,
    update?: SonicoreAdminNetworkUpdate): Promise<SonicoreAdminNetworkBody> {
    const globalUrl = update?.proxy_url;
    const githubUrl = update?.github?.proxy_url;
    if (!address.startsWith('https://') || !isSonicoreAdminPublicUrl(globalUrl ?? '', true) ||
      !isSonicoreAdminPublicUrl(githubUrl ?? '', true)) { throw new Error(); }
    const patch: SonicoreAdminNetwork = { network: { proxy_url: globalUrl,
      github: update?.github ? { proxy_url: githubUrl, use_global: update.github.use_global } : undefined } };
    const result = await SonicoreClient.request<SonicoreAdminNetwork>(address, token, 'admin/settings/network',
      update ? JSON.stringify(patch) : undefined, update ? 'PUT' : 'GET');
    const storedGlobal = result.network.proxy_url ?? '';
    const storedGithub = result.network.github?.proxy_url ?? '';
    return {
      globalUrl: isSonicoreAdminPublicUrl(storedGlobal, true) ? storedGlobal : '',
      globalConfigured: storedGlobal !== '',
      githubUrl: isSonicoreAdminPublicUrl(storedGithub, true) ? storedGithub : '',
      githubConfigured: storedGithub !== '',
      useGlobal: result.network.github?.use_global === true
    };
  }

  static async updateSystem(address: string, token: string,
    update: SonicoreAdminSystemUpdate): Promise<SonicoreAdminSystemBody> {
    if (update.plugins?.github_token && !address.startsWith('https://')) {
      throw new Error(sonicoreString($r('app.string.admin_token_https')));
    }
    const patch: SonicoreAdminSystemPatch = { system: update };
    const result = await SonicoreClient.request<SonicoreAdminSystem>(address, token, 'admin/settings/system',
      JSON.stringify(patch), 'PUT');
    return result.system;
  }

  static async systemWarnings(address: string, token: string, recheck: boolean): Promise<SonicoreAdminWarning[]> {
    return await SonicoreClient.request<SonicoreAdminWarning[]>(address, token, 'admin/system/warnings', undefined,
      recheck ? 'POST' : 'GET');
  }

  static async jukeboxes(address: string, token: string): Promise<SonicoreAdminJukebox[]> {
    const result = await SonicoreClient.request<SonicoreAdminJukeboxList>(address, token, 'jukeboxes');
    return result.jukeboxes ?? [];
  }
}
