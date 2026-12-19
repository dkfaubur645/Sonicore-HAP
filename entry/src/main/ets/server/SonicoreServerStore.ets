import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { sonicoreString } from '../SonicoreStrings';

export interface SonicoreServerProfile {
  address: string;
  accounts: SonicoreAccount[];
  current: string;
}

export interface SonicoreAccount {
  id: string;
  username: string;
}

interface SonicoreServerAddress {
  address: string;
}

const PROFILES_KEY: string = 'server_accounts_v2';

export class SonicoreServerStore {
  static async load(context: common.Context): Promise<SonicoreServerProfile[]> {
    const store: preferences.Preferences = await preferences.getPreferences(context, { name: 'sonicore_servers' });
    if (!await store.has(PROFILES_KEY)) {
      const addresses: preferences.ValueType = await store.get('server_profiles', '[]');
      if (typeof addresses !== 'string') {
        throw new Error(sonicoreString($r('app.string.err_saved_servers')));
      }
      const previous: SonicoreServerAddress[] = JSON.parse(addresses);
      if (!Array.isArray(previous)) {
        throw new Error(sonicoreString($r('app.string.err_server_list_format')));
      }
      const profiles: SonicoreServerProfile[] = [];
      for (const profile of previous) {
        if (!profile || typeof profile.address !== 'string') {
          throw new Error(sonicoreString($r('app.string.err_server_list_format')));
        }
        if (profiles.some((item: SonicoreServerProfile): boolean => item.address === profile.address)) { continue; }
        profiles.push({ address: profile.address, accounts: [], current: '' });
      }
      return profiles;
    }
    const stored: preferences.ValueType = await store.get(PROFILES_KEY, '[]');
    if (typeof stored !== 'string') {
      throw new Error(sonicoreString($r('app.string.err_saved_servers')));
    }
    const profiles: SonicoreServerProfile[] = JSON.parse(stored);
    if (!Array.isArray(profiles)) {
      throw new Error(sonicoreString($r('app.string.err_server_list_format')));
    }
    for (const profile of profiles) {
      if (!profile || typeof profile.address !== 'string' || typeof profile.current !== 'string' ||
        !Array.isArray(profile.accounts)) {
        throw new Error(sonicoreString($r('app.string.err_server_list_format')));
      }
      profile.accounts = profile.accounts.filter((account: SonicoreAccount): boolean =>
        !!account && typeof account.id === 'string' && account.id.startsWith('user:') &&
        account.id.length > 'user:'.length && typeof account.username === 'string');
      if (!profile.accounts.some((account: SonicoreAccount): boolean => account.id === profile.current)) {
        profile.current = '';
      }
    }
    return profiles;
  }

  static async save(context: common.Context, profiles: SonicoreServerProfile[]): Promise<void> {
    const store: preferences.Preferences = await preferences.getPreferences(context, { name: 'sonicore_servers' });
    await store.put(PROFILES_KEY, JSON.stringify(profiles));
    await store.flush();
  }
}
