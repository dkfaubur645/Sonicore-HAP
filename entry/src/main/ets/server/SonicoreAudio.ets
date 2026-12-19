import { rcp } from '@kit.RemoteCommunicationKit';
import { common } from '@kit.AbilityKit';
import { SonicoreTrack, SonicoreSession, SonicoreUnauthorizedError } from './SonicoreClient';
import { withSonicoreSession } from './SonicoreSessions';
import { SonicoreAudioCache } from './SonicoreAudioCache';
import { sonicoreString } from '../SonicoreStrings';

export type SonicoreQuality = 'standard' | 'high' | 'lossless';
export const SONICORE_AUDIO_WINDOW_SECONDS = 20;

export class SonicoreAudio {
  static async cover(address: string, id: string): Promise<ArrayBuffer | undefined> {
    const connection = rcp.createSession({ requestConfiguration: {
      transfer: { autoRedirect: false, timeout: { connectMs: 8000, transferMs: 15000 } }
    } });
    try {
      return await withSonicoreSession<ArrayBuffer | undefined>(address, async (auth: SonicoreSession) => {
        const endpoint = `${address}/api/c/${encodeURIComponent(auth.session_token)}/${encodeURIComponent(id)}`;
        const response = await connection.fetch(new rcp.Request(`${endpoint}?size=256`, 'GET'));
        if (response.statusCode === 401) { throw new SonicoreUnauthorizedError(); }
        return response.statusCode === 200 ? response.body : undefined;
      });
    } finally {
      connection.close();
    }
  }

  private connection: rcp.Session = rcp.createSession({ requestConfiguration: {
    transfer: { autoRedirect: false, timeout: { connectMs: 8000, transferMs: 60000 } }
  } });
  private closed: boolean = false;

  private context?: common.Context;

  constructor(context?: common.Context) { this.context = context; }

  close(): void {
    if (!this.closed) { this.closed = true; this.connection.close(); }
  }

  private ensureOpen(): void {
    if (this.closed) { throw new Error(sonicoreString($r('app.string.err_track'))); }
  }

  private async fetch(address: string, id: string, quality: SonicoreQuality,
    query: string): Promise<ArrayBuffer | undefined> {
    this.ensureOpen();
    return withSonicoreSession<ArrayBuffer | undefined>(address, async (auth: SonicoreSession) => {
      this.ensureOpen();
      const context = this.context;
      const name = context && auth.user_id ? SonicoreAudioCache.key([address, auth.user_id, quality, id, query]) : '';
      if (context && name) {
        const cached = await SonicoreAudioCache.read(context, name);
        this.ensureOpen();
        if (cached) { return cached; }
      }
      this.ensureOpen();
      const endpoint = `${address}/api/s/${encodeURIComponent(auth.session_token)}/${encodeURIComponent(id)}`;
      const response = await this.connection.fetch(new rcp.Request(`${endpoint}?quality=${quality}&${query}`, 'GET'))
        .catch(() => { throw new Error(sonicoreString($r('app.string.err_track'))); });
      this.ensureOpen();
      if (response.statusCode === 401) { throw new SonicoreUnauthorizedError(); }
      if (response.statusCode === 416 && query.startsWith('start=')) { return undefined; }
      if (response.statusCode !== 200 || !response.body || !response.body.byteLength) {
        throw new Error(sonicoreString($r('app.string.err_audio_segment'), response.statusCode));
      }
      if (context && name) { SonicoreAudioCache.write(context, name, response.body); }
      return response.body;
    });
  }

  async init(address: string, id: string, quality: SonicoreQuality): Promise<Uint8Array> {
    const bytes = await this.fetch(address, id, quality, 'init=1');
    if (!bytes) { throw new Error(sonicoreString($r('app.string.err_audio_init'))); }
    return new Uint8Array(bytes);
  }

  async segment(address: string, id: string, quality: SonicoreQuality, start: number):
    Promise<ArrayBuffer | undefined> {
    return this.fetch(address, id, quality, `start=${start}&duration=${SONICORE_AUDIO_WINDOW_SECONDS}`);
  }

  async load(address: string, track: SonicoreTrack, quality: SonicoreQuality,
    progress: (ratio: number) => void): Promise<Uint8Array> {
    const parts: Uint8Array[] = [];
    let size = 0;
    await this.stream(address, track, quality, progress, (part: Uint8Array): Promise<void> => {
      size += part.byteLength;
      if (size > 32 * 1024 * 1024) { throw new Error(sonicoreString($r('app.string.err_audio_limit'))); }
      parts.push(part);
      return Promise.resolve();
    });
    const bytes = new Uint8Array(size);
    let offset = 0;
    for (const part of parts) { bytes.set(part, offset); offset += part.byteLength; }
    return bytes;
  }

  async stream(address: string, track: SonicoreTrack, quality: SonicoreQuality,
    progress: (ratio: number) => void, append: (part: Uint8Array) => Promise<void>): Promise<void> {
    if (!Number.isFinite(track.duration) || track.duration <= 0) {
      throw new Error(sonicoreString($r('app.string.err_duration')));
    }
    const init = await this.init(address, track.id, quality);
    this.ensureOpen();
    await append(init);
    let lastSequence = -1;
    // Adjacent Sonicore responses both include the boundary fragment. Keep it once.
    for (let start = 0; start < track.duration + 1; start += SONICORE_AUDIO_WINDOW_SECONDS) {
      this.ensureOpen();
      const chunk = await this.segment(address, track.id, quality, start);
      this.ensureOpen();
      if (!chunk) { break; }
      lastSequence = await this.appendFragments(chunk, lastSequence, append);
      progress(Math.min(1, (start + SONICORE_AUDIO_WINDOW_SECONDS) / track.duration));
    }
    if (lastSequence < 0) { throw new Error(sonicoreString($r('app.string.err_audio_empty'))); }
  }

  async appendFragments(chunk: ArrayBuffer, lastSequence: number,
    append: (part: Uint8Array) => Promise<void>): Promise<number> {
    const view = new DataView(chunk);
    let fragment = -1;
    let sequence = -1;
    for (let offset = 0; offset + 8 <= view.byteLength;) {
      const length = view.getUint32(offset);
      const kind = view.getUint32(offset + 4);
      if (length < 8 || offset + length > view.byteLength) {
        throw new Error(sonicoreString($r('app.string.err_audio_format')));
      }
      if (kind === 0x6D6F6F66 && length >= 24 && view.getUint32(offset + 12) === 0x6D666864) {
        fragment = offset;
        sequence = view.getUint32(offset + 20);
      } else if (kind === 0x6D646174 && fragment >= 0 && sequence > lastSequence) {
        const end = offset + length;
        const bytes = new Uint8Array(chunk, fragment, end - fragment);
        this.ensureOpen();
        await append(bytes);
        lastSequence = sequence;
        fragment = -1;
      }
      offset += length;
    }
    return lastSequence;
  }
}
