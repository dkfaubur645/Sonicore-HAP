import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';

export const DEFAULT_AUDIO_CACHE_MB = 1024;
const CACHE_LIMIT = 'limit_mb';
const MB = 1024 * 1024;

interface AudioCacheEntry {
  name: string;
  size: number;
  touched: number;
}

export class SonicoreAudioCache {
  private static work: Promise<void> = Promise.resolve();
  private static root: string = '';
  private static limit: number = DEFAULT_AUDIO_CACHE_MB;
  private static size: number = 0;
  private static entries: Map<string, AudioCacheEntry> = new Map();

  private static run<T>(action: () => Promise<T>): Promise<T> {
    const result = SonicoreAudioCache.work.then(action);
    SonicoreAudioCache.work = result.then(() => {}, () => {});
    return result;
  }

  private static store(context: common.Context): Promise<preferences.Preferences> {
    return preferences.getPreferences(context, { name: 'sonicore_audio_cache' });
  }

  static async getLimit(context: common.Context): Promise<number> {
    const store = await SonicoreAudioCache.store(context);
    const value = await store.get(CACHE_LIMIT, DEFAULT_AUDIO_CACHE_MB);
    return typeof value === 'number' && Number.isInteger(value) && value >= 0 && value <= 8192 ?
      value : DEFAULT_AUDIO_CACHE_MB;
  }

  static getUsageBytes(context: common.Context): Promise<number | undefined> {
    return SonicoreAudioCache.run<number | undefined>(async () => {
      try {
        const root = `${context.cacheDir}/sonicore-audio-v1`;
        if (!await SonicoreAudioCache.exists(root)) { return 0; }
        let bytes = 0;
        for (const name of await fileIo.listFile(root)) {
          if (!/^[0-9a-f]{64}$/.test(name)) { continue; }
          const stat = await fileIo.stat(`${root}/${name}`);
          if (stat.isFile()) { bytes += stat.size; }
        }
        return bytes;
      } catch (_) {
        return undefined;
      }
    });
  }

  static setLimit(context: common.Context, limit: number): Promise<void> {
    return SonicoreAudioCache.run<void>(async () => {
      if (!Number.isInteger(limit) || limit < 0 || limit > 8192) { throw new Error(); }
      const store = await SonicoreAudioCache.store(context);
      await store.put(CACHE_LIMIT, limit);
      await store.flush();
      await SonicoreAudioCache.prepare(context);
      SonicoreAudioCache.limit = limit;
      await SonicoreAudioCache.trim(0);
      if (SonicoreAudioCache.size > limit * MB) { throw new Error(); }
    });
  }

  private static async prepare(context: common.Context): Promise<void> {
    const root = `${context.cacheDir}/sonicore-audio-v1`;
    const exists = await SonicoreAudioCache.exists(root);
    if (SonicoreAudioCache.root === root && exists) { return; }
    const limit = await SonicoreAudioCache.getLimit(context);
    if (!exists) { await fileIo.mkdir(root, true); }
    const entries: AudioCacheEntry[] = [];
    for (const name of await fileIo.listFile(root)) {
      const path = `${root}/${name}`;
      if (name.endsWith('.tmp')) { await fileIo.unlink(path).catch(() => {}); }
      if (!/^[0-9a-f]{64}$/.test(name)) { continue; }
      try {
        const stat = await fileIo.stat(path);
        if (stat.isFile() && stat.size > 0) {
          entries.push({ name: name, size: stat.size, touched: Math.max(stat.atime, stat.mtime) });
        }
      } catch (_) {}
    }
    entries.sort((a: AudioCacheEntry, b: AudioCacheEntry): number => a.touched - b.touched);
    SonicoreAudioCache.entries.clear();
    SonicoreAudioCache.size = 0;
    for (const entry of entries) { SonicoreAudioCache.add(entry); }
    SonicoreAudioCache.root = root;
    SonicoreAudioCache.limit = limit;
    await SonicoreAudioCache.trim(0);
  }

  private static async exists(path: string): Promise<boolean> {
    try {
      return await fileIo.access(path);
    } catch (error) {
      if (error.code === 13900002) { return false; }
      throw new Error(`Cache access failed: ${error.code}`);
    }
  }

  private static add(entry: AudioCacheEntry): void {
    SonicoreAudioCache.entries.set(entry.name, entry);
    SonicoreAudioCache.size += entry.size;
  }

  private static forget(entry: AudioCacheEntry): void {
    SonicoreAudioCache.entries.delete(entry.name);
    SonicoreAudioCache.size -= entry.size;
  }

  private static async trim(incoming: number): Promise<void> {
    for (const entry of SonicoreAudioCache.entries.values()) {
      if (SonicoreAudioCache.size + incoming <= SonicoreAudioCache.limit * MB) { break; }
      const path = `${SonicoreAudioCache.root}/${entry.name}`;
      try {
        await fileIo.unlink(path);
      } catch (_) {
        if (await SonicoreAudioCache.exists(path).catch(() => true)) { continue; }
      }
      SonicoreAudioCache.forget(entry);
    }
  }

  static key(parts: string[]): string {
    try {
      const md = cryptoFramework.createMd('SHA256');
      md.updateSync({ data: new util.TextEncoder().encodeInto(JSON.stringify(parts)) });
      const hash = md.digestSync();
      let name = '';
      for (let i = 0; i < hash.data.length; i++) { name += hash.data[i].toString(16).padStart(2, '0'); }
      return name;
    } catch (error) {
      hilog.warn(0x0000, 'SonicoreAudioCache', 'Digest failed: %{public}s', String(error.code));
      return '';
    }
  }

  static read(context: common.Context, name: string): Promise<ArrayBuffer | undefined> {
    return SonicoreAudioCache.run<ArrayBuffer | undefined>(async () => {
      await SonicoreAudioCache.prepare(context);
      const entry = SonicoreAudioCache.entries.get(name);
      if (!entry || !SonicoreAudioCache.limit) { return undefined; }
      const path = `${SonicoreAudioCache.root}/${name}`;
      try {
        const bytes = new ArrayBuffer(entry.size);
        const file = await fileIo.open(path, fileIo.OpenMode.READ_ONLY);
        try {
          if (await fileIo.read(file.fd, bytes) !== entry.size) { throw new Error('Short cache read'); }
        } finally { await fileIo.close(file); }
        try { fileIo.utimes(path, Date.now()); } catch (_) {}
        SonicoreAudioCache.entries.delete(name);
        SonicoreAudioCache.entries.set(name, entry);
        return bytes;
      } catch (error) {
        await fileIo.unlink(path).catch(() => {});
        SonicoreAudioCache.forget(entry);
        throw new Error(`Cache file read failed: ${error.code}`);
      }
    }).catch((error: Error) => {
      hilog.warn(0x0000, 'SonicoreAudioCache', 'Cache read failed: %{public}s', error.message);
      return undefined;
    });
  }

  static write(context: common.Context, name: string, bytes: ArrayBuffer): Promise<void> {
    return SonicoreAudioCache.run<void>(async () => {
      await SonicoreAudioCache.prepare(context);
      if (!bytes.byteLength || bytes.byteLength > SonicoreAudioCache.limit * MB ||
        SonicoreAudioCache.entries.has(name)) { return; }
      await SonicoreAudioCache.trim(bytes.byteLength);
      if (SonicoreAudioCache.size + bytes.byteLength > SonicoreAudioCache.limit * MB) { return; }
      const path = `${SonicoreAudioCache.root}/${name}`;
      const temp = `${path}.tmp`;
      try {
        const file = await fileIo.open(temp, fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC | fileIo.OpenMode.WRITE_ONLY);
        try {
          if (await fileIo.write(file.fd, bytes) !== bytes.byteLength) { throw new Error('Short cache write'); }
        } finally { await fileIo.close(file); }
        await fileIo.rename(temp, path);
        SonicoreAudioCache.add({ name: name, size: bytes.byteLength, touched: Date.now() });
      } catch (error) {
        await fileIo.unlink(temp).catch(() => {});
        throw new Error(`Cache file write failed: ${error.code}`);
      }
    }).catch((error: Error) => {
      hilog.warn(0x0000, 'SonicoreAudioCache', 'Cache write failed: %{public}s', error.message);
    });
  }
}
