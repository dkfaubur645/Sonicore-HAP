import { util } from '@kit.ArkTS';
import { asset } from '@kit.AssetStoreKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { SonicoreClient, SonicoreSession, SonicoreUnauthorizedError } from './SonicoreClient';
import { sonicoreString } from '../SonicoreStrings';

export const sonicoreSessions: Map<string, SonicoreSession> = new Map<string, SonicoreSession>();
const accountSessions = new Map<string, SonicoreSession>();
const selectedAccounts = new Map<string, string>();
const selectionVersions = new Map<string, number>();
const signingOut = new Set<string>();
const refreshing = new Map<string, Promise<SonicoreSession | undefined>>();
const sessionListeners = new Set<(address: string) => void>();

export function watchSonicoreSessions(listener: (address: string) => void): () => void {
  sessionListeners.add(listener);
  return (): void => { sessionListeners.delete(listener); };
}

function notifySessionChanged(address: string): void {
  sessionListeners.forEach((listener: (address: string) => void): void => { listener(address); });
}

function accountKey(address: string, id: string): string {
  return JSON.stringify([address, id]);
}

export function selectSonicoreAccount(address: string, id: string): void {
  selectionVersions.set(address, (selectionVersions.get(address) ?? 0) + 1);
  selectedAccounts.delete(address);
  sonicoreSessions.delete(address);
  if (id) {
    selectedAccounts.set(address, id);
    const auth = accountSessions.get(accountKey(address, id));
    if (auth) { sonicoreSessions.set(address, auth); }
  }
  notifySessionChanged(address);
}

function assetKey(address: string, id: string): asset.AssetMap {
  const digest = cryptoFramework.createMd('SHA256');
  const key = `sonicore-account:${accountKey(address, id)}`;
  digest.updateSync({ data: new util.TextEncoder().encodeInto(key) });
  return new Map<asset.Tag, asset.Value>([[asset.Tag.ALIAS, digest.digestSync().data]]);
}

async function readCredential(address: string, id: string): Promise<string> {
  if (!address.startsWith('https://')) {
    return '';
  }
  const query = assetKey(address, id);
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
  try {
    const records = await asset.query(query);
    const secret = records[0]?.get(asset.Tag.SECRET);
    return secret instanceof Uint8Array ? util.TextDecoder.create('utf-8').decodeToString(secret) : '';
  } catch (error) {
    if (error.code === asset.ErrorCode.NOT_FOUND) {
      return '';
    }
    throw new Error(sonicoreString($r('app.string.err_read_credentials')));
  }
}

async function clearCredential(address: string, id: string): Promise<void> {
  if (!address.startsWith('https://')) {
    return;
  }
  try {
    await asset.remove(assetKey(address, id));
  } catch (error) {
    if (error.code !== asset.ErrorCode.NOT_FOUND) {
      throw new Error(sonicoreString($r('app.string.err_sign_out')));
    }
  }
}

async function writeCredential(address: string, id: string, token: string): Promise<void> {
  if (!address.startsWith('https://')) {
    return;
  }
  const attributes = assetKey(address, id);
  attributes.set(asset.Tag.SECRET, new util.TextEncoder().encodeInto(token));
  attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
  attributes.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
  attributes.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
  await asset.add(attributes);
}

export async function rememberSession(address: string, id: string, auth: SonicoreSession): Promise<void> {
  try {
    await writeCredential(address, id, auth.refresh_token);
  } finally {
    accountSessions.set(accountKey(address, id), auth);
    if (selectedAccounts.get(address) === id) {
      sonicoreSessions.set(address, auth);
      notifySessionChanged(address);
    }
  }
}

async function rotateSession(address: string, id: string): Promise<SonicoreSession | undefined> {
  const key = accountKey(address, id);
  const credential = accountSessions.get(key)?.refresh_token ?? await readCredential(address, id);
  if (!credential) {
    return undefined;
  }
  let auth: SonicoreSession;
  try {
    auth = await SonicoreClient.refresh(address, credential);
  } catch (error) {
    if (error instanceof SonicoreUnauthorizedError) {
      accountSessions.delete(key);
      if (selectedAccounts.get(address) === id) {
        sonicoreSessions.delete(address);
        notifySessionChanged(address);
      }
      await clearCredential(address, id);
      return undefined;
    }
    throw new Error(error instanceof Error ? error.message : sonicoreString($r('app.string.err_restore')));
  }
  if (!matchesSonicoreAccount(id, auth)) {
    await clearCredential(address, id);
    return undefined;
  }
  await rememberSession(address, id, auth);
  return auth;
}

export function getAccountSession(address: string, id: string): SonicoreSession | undefined {
  return accountSessions.get(accountKey(address, id));
}

export function isSelectedSonicoreAccount(address: string, id: string): boolean {
  return id.length > 0 && selectedAccounts.get(address) === id;
}

export function matchesSonicoreAccount(id: string, auth: SonicoreSession): boolean {
  return id === `user:${auth.user_id}`;
}

export async function refreshSession(address: string, id: string): Promise<SonicoreSession | undefined> {
  const key = accountKey(address, id);
  if (signingOut.has(key)) { return undefined; }
  const active = refreshing.get(key);
  if (active) {
    return active;
  }
  const pending = rotateSession(address, id);
  refreshing.set(key, pending);
  try {
    return await pending;
  } finally {
    refreshing.delete(key);
  }
}

export async function withSonicoreSession<T>(address: string, action: (auth: SonicoreSession) => Promise<T>): Promise<T> {
  const id = selectedAccounts.get(address);
  const version = selectionVersions.get(address);
  if (!id || signingOut.has(accountKey(address, id))) {
    throw new SonicoreUnauthorizedError(sonicoreString($r('app.string.err_expired')));
  }
  const auth = sonicoreSessions.get(address) ?? await refreshSession(address, id);
  if (auth && selectionVersions.get(address) === version) {
    try {
      const result = await action(auth);
      if (selectionVersions.get(address) === version) { return result; }
    } catch (error) {
      if (!(error instanceof SonicoreUnauthorizedError)) {
        if (error instanceof Error) { throw error; }
        throw new Error(sonicoreString($r('app.string.err_request')));
      }
      const current = sonicoreSessions.get(address);
      if (current && selectionVersions.get(address) === version) {
        const next = current !== auth ? current : await refreshSession(address, id);
        if (next && selectionVersions.get(address) === version) {
          const result = await action(next);
          if (selectionVersions.get(address) === version) { return result; }
        }
      }
    }
  }
  throw new SonicoreUnauthorizedError(sonicoreString($r('app.string.err_expired')));
}

export async function renewSonicoreMediaSession(address: string): Promise<void> {
  const id = selectedAccounts.get(address);
  const version = selectionVersions.get(address);
  if (!id || !sonicoreSessions.has(address)) { return; }
  await withSonicoreSession<void>(address, async (auth: SonicoreSession): Promise<void> => {
    const token = await SonicoreClient.renewMediaSession(address, auth);
    if (!token || token === auth.session_token || selectionVersions.get(address) !== version ||
      sonicoreSessions.get(address) !== auth || signingOut.has(accountKey(address, id))) { return; }
    const updated: SonicoreSession = {
      token: auth.token, refresh_token: auth.refresh_token, session_token: token,
      user_id: auth.user_id, username: auth.username, role: auth.role
    };
    accountSessions.set(accountKey(address, id), updated);
    sonicoreSessions.set(address, updated);
    notifySessionChanged(address);
  });
}

export async function signOut(address: string, revokeRemote: boolean = true,
  id: string = selectedAccounts.get(address) ?? ''): Promise<void> {
  if (!id) { return; }
  const key = accountKey(address, id);
  signingOut.add(key);
  try {
    await refreshing.get(key)?.catch(() => undefined);
    const credential = revokeRemote ? (accountSessions.get(key)?.refresh_token ?? await readCredential(address, id)) : '';
    await clearCredential(address, id);
    accountSessions.delete(key);
    if (selectedAccounts.get(address) === id) { selectSonicoreAccount(address, ''); }
    if (credential) { await SonicoreClient.revoke(address, credential).catch(() => undefined); }
  } finally {
    signingOut.delete(key);
  }
}
