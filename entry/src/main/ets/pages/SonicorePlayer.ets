import { media } from '@kit.MediaKit';
import { image } from '@kit.ImageKit';
import { common, wantAgent } from '@kit.AbilityKit';
import { avSession } from '@kit.AVSessionKit';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { webview } from '@kit.ArkWeb';
import { util } from '@kit.ArkTS';
import { SonicoreClient, SonicoreSession, SonicoreTrack } from '../server/SonicoreClient';
import { sonicorePerformers } from '../SonicorePerformers';
import { SonicorePlaylistPicker } from './SonicorePlaylistPicker';
import { SONICORE_AUDIO_WINDOW_SECONDS, SonicoreAudio, SonicoreQuality } from '../server/SonicoreAudio';
import { withSonicoreSession } from '../server/SonicoreSessions';
import { sonicoreString } from '../SonicoreStrings';

const MSE_PAGE = 'resource://rawfile/sonicore_mse.html';
const SEEK_TRACK_COLOR = '#CADAD1';
const SEEK_BUFFER_COLOR = '#9FCDB7';

export interface SonicoreBufferedRange {
  start: number;
  end: number;
}

export class SonicorePlaybackSnapshot {
  trackId: string = '';
  title: string = '';
  artist: string = '';
  album: string = '';
  coverId: string = '';
  playing: boolean = false;
  loading: boolean = false;
  ready: boolean = false;
  started: boolean = false;
  actuallyPlaying: boolean = false;
  playedFraction: number = 0;
  bufferedRanges: SonicoreBufferedRange[] = [];
}

export interface SonicorePlaybackControls {
  togglePlayback: () => void;
  playQueueIndex: (index: number) => void;
  stop: () => void;
}

@Component
export struct SonicorePlayer {
  @Prop serverAddress: string = '';
  @Prop showPlayerControls: boolean = true;
  @StorageProp('sonicorePlaybackWake') @Watch('wakeMse') private playbackWake: number = 0;
  @Prop queue: SonicoreTrack[] = [];
  @Prop playRequest: number = -1;
  @Prop @Watch('requestChanged') playRevision: number = 0;
  @Prop playOnRequest: boolean = false;
  @Prop preservePlayback: boolean = false;
  @Prop @Watch('modeChanged') queueMode: string = 'normal';
  @Prop shuffleOrder: number[] = [];
  @Prop shuffleIndex: number = 0;
  onOpenSettings: () => void = () => {};
  onQueueIndex: (index: number, id: string, revision: number) => boolean = () => true;
  onQueueMode: (mode: string, revision: number) => boolean = () => true;
  onOpenQueue: () => void = () => {};
  onPlaybackChanged: (snapshot: SonicorePlaybackSnapshot, revision: number) => void = () => {};
  registerControls: (controls: SonicorePlaybackControls | undefined) => void = () => {};
  @State private index: number = -1;
  @State private title: string = '';
  @State private album: string = '';
  @State private artist: string = '';
  @State private coverArt: image.PixelMap | undefined = undefined;
  @State private repeat: number = 0;
  @State private quality: SonicoreQuality = 'standard';
  @State private favorite: boolean = false;
  @State private favoriteKnown: boolean = false;
  @State private favoriteBusy: boolean = false;
  @State private favoriteMessage: string = '';
  @State private positionMs: number = 0;
  @State private durationMs: number = 0;
  @State private bufferedTrackColor: ResourceColor | LinearGradient = SEEK_TRACK_COLOR;
  @State private playing: boolean = false;
  @State private ready: boolean = false;
  @State private loading: boolean = false;
  @State private bufferSweep: boolean = false;
  @State private dragging: boolean = false;
  @State private progress: number = 0;
  @State private message: string = '';
  @State private qualityShown: boolean = false;
  @State private playlistShown: boolean = false;
  @State private playlistTrackIds: string[] = [];
  private generation: number = 0;
  private activeQueueRevision: number = -1;
  private disposed: boolean = false;
  private trackId: string = '';
  private coverId: string = '';
  private playbackStarted: boolean = false;
  private trackRevision: number = 0;
  private favoriteWrite: Promise<void> = Promise.resolve();
  private resumeMs: number = 0;
  private autoPlay: boolean = true;
  private historyRecorded: boolean = false;
  private player?: media.AVPlayer;
  private source?: SonicoreAudio;
  private mseController: webview.WebviewController = new webview.WebviewController();
  private msePageReady: boolean = false;
  private mseGeneration: number = -1;
  private mseTimer: number = -1;
  private mseWantsPlay: boolean = false;
  private mseBufferedSnapshot: string = '';
  private bufferedRanges: SonicoreBufferedRange[] = [];
  private mseFallback?: () => void;
  private mseFill?: (fields: string[]) => Promise<void>;
  private mediaContext?: common.UIAbilityContext;
  private mediaSession?: avSession.AVSession;
  private mediaWork: Promise<void> = Promise.resolve();
  private backgroundWork: Promise<void> = Promise.resolve();
  private backgroundActive: boolean = false;
  private mediaPending: boolean = false;
  private playbackDirty: boolean = false;
  private metadataDirty: boolean = true;
  private mediaState: avSession.PlaybackState = avSession.PlaybackState.PLAYBACK_STATE_IDLE;
  private lastPositionUpdate: number = 0;
  private mediaPositionMs: number = 0;

  aboutToAppear(): void {
    this.disposed = false;
    this.registerControls({
      togglePlayback: () => { if (!this.disposed) { this.setPlaying(!this.playing); } },
      playQueueIndex: (index: number) => { this.open(index); },
      stop: () => { this.stopPlayer(); }
    });
    this.requestChanged();
    this.modeChanged();
  }

  aboutToDisappear(): void {
    this.stopPlayer();
  }

  private stopPlayer(): void {
    if (this.disposed) { return; }
    this.disposed = true;
    this.registerControls(undefined);
    this.generation++;
    this.trackRevision++;
    this.dispose();
    this.syncBackground(false);
    this.mediaWork = this.mediaWork.then(async () => {
      const session = this.mediaSession;
      this.mediaSession = undefined;
      await session?.destroy();
    }).catch(() => {});
  }

  private publishPlayback(): void {
    if (this.disposed || this.activeQueueRevision !== this.playRevision) { return; }
    const snapshot = new SonicorePlaybackSnapshot();
    snapshot.trackId = this.trackId;
    snapshot.title = this.title;
    snapshot.artist = this.artist;
    snapshot.album = this.album;
    snapshot.coverId = this.coverId;
    snapshot.playing = this.playing;
    snapshot.loading = this.loading;
    snapshot.ready = this.ready;
    snapshot.started = this.playbackStarted;
    snapshot.actuallyPlaying = this.playing && this.mediaState === avSession.PlaybackState.PLAYBACK_STATE_PLAY;
    snapshot.playedFraction = this.durationMs > 0 && Number.isFinite(this.mediaPositionMs) ?
      Math.min(1, Math.max(0, this.mediaPositionMs / this.durationMs)) : 0;
    snapshot.bufferedRanges = this.bufferedRanges;
    this.onPlaybackChanged(snapshot, this.activeQueueRevision);
  }

  private async ensureMediaSession(context: common.UIAbilityContext): Promise<avSession.AVSession | undefined> {
    if (this.mediaSession) { return this.mediaSession; }
    const session = await avSession.createAVSession(context, sonicoreString($r('app.string.EntryAbility_label')), 'audio');
    try {
      session.on('play', () => { if (!this.disposed) { this.setPlaying(true); } });
      session.on('pause', () => { if (!this.disposed) { this.setPlaying(false); } });
      session.on('seek', (time: number) => { if (!this.disposed) { this.seekTo(time); } });
      session.on('playPrevious', () => { if (!this.disposed) { this.previous(); } });
      session.on('playNext', () => { if (!this.disposed) { this.next(); } });
      await session.activate();
      this.mediaSession = session;
      this.metadataDirty = true;
      return session;
    } catch (_) {
      await session.destroy().catch(() => {});
      return undefined;
    }
  }

  private syncMedia(metadata: boolean = false): void {
    if (metadata) { this.metadataDirty = true; }
    this.playbackDirty = true;
    if (this.disposed || this.mediaPending || !this.mediaContext || !this.trackId) { return; }
    const context = this.mediaContext;
    this.mediaPending = true;
    this.mediaWork = this.mediaWork.then(async () => {
      try {
        if (this.disposed) { return; }
        const session = await this.ensureMediaSession(context);
        if (!session || this.disposed) { return; }
        if (this.metadataDirty) {
          this.metadataDirty = false;
          const data: avSession.AVMetadata = {
            assetId: this.trackId, title: this.title, artist: this.artist, album: this.album,
            duration: this.durationMs
          };
          if (this.coverArt) { data.mediaImage = this.coverArt; }
          await session.setAVMetadata(data).catch(() => {
            if (data.mediaImage && data.assetId === this.trackId) {
              data.mediaImage = undefined;
              return session.setAVMetadata(data);
            }
            return Promise.resolve();
          }).catch(() => {});
        }
        if (this.disposed) { return; }
        this.playbackDirty = false;
        await session.setAVPlaybackState({
          state: this.mediaState, speed: 1,
          position: { elapsedTime: this.mediaPositionMs, updateTime: Date.now() }
        });
      } catch (_) {
      } finally {
        this.mediaPending = false;
        if (this.mediaSession && (this.metadataDirty || this.playbackDirty)) { this.syncMedia(); }
      }
    });
  }

  private syncBackground(playing: boolean): void {
    const context = this.mediaContext;
    if (!context) { return; }
    this.backgroundWork = this.backgroundWork.then(async () => {
      if (!playing) {
        if (this.backgroundActive) {
          await backgroundTaskManager.stopBackgroundRunning(context);
          this.backgroundActive = false;
        }
        return;
      }
      if (this.disposed || !this.playing || this.backgroundActive) { return; }
      await this.mediaWork;
      if (!this.mediaSession || this.disposed || !this.playing) { return; }
      const launchAgent = await wantAgent.getWantAgent({
        wants: [{ bundleName: context.abilityInfo.bundleName, abilityName: context.abilityInfo.name }],
        operationType: wantAgent.OperationType.START_ABILITY,
        requestCode: 0,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      if (this.disposed || !this.playing) { return; }
      await backgroundTaskManager.startBackgroundRunning(context, backgroundTaskManager.BackgroundMode.AUDIO_PLAYBACK,
        launchAgent);
      this.backgroundActive = true;
    }).catch(() => {});
  }

  private requestChanged(): void {
    const revision = this.playRevision;
    Promise.resolve().then(() => {
      if (!this.disposed && this.playRevision === revision) {
        this.activeQueueRevision = revision;
        const index = this.playRequest;
        if (index >= 0) {
          if (this.preservePlayback && this.trackId && this.queue[index]?.id === this.trackId) {
            this.index = index;
            this.publishPlayback();
           } else {
             this.open(index, false, false, this.playOnRequest);
           }
         } else if (this.preservePlayback && this.trackId) {
           this.index = -1;
           this.publishPlayback();
         } else {
          this.generation++;
          this.trackRevision++;
          this.dispose();
          this.index = -1;
          this.trackId = '';
          this.coverId = '';
          this.playbackStarted = false;
          this.title = '';
          this.album = '';
          this.artist = '';
          this.coverArt = undefined;
          this.ready = false;
          this.loading = false;
          this.bufferSweep = false;
          this.playing = false;
          this.positionMs = 0;
          this.mediaPositionMs = 0;
          this.durationMs = 0;
          this.message = '';
          this.syncBackground(false);
          this.publishPlayback();
        }
      }
    });
  }

  private modeChanged(): void {
    this.repeat = this.queueMode === 'all' ? 1 : this.queueMode === 'one' ? 2 : this.queueMode === 'shuffle' ? 3 : 0;
    if (this.ready && this.player) { this.player.loop = this.repeat === 2; }
  }

  private cycleQueueMode(): void {
    const modes: string[] = ['normal', 'all', 'one', 'shuffle'];
    const next = (this.repeat + 1) % modes.length;
    if (this.onQueueMode(modes[next], this.playRevision)) {
      this.repeat = next;
      if (this.ready && this.player) { this.player.loop = next === 2; }
    }
  }

  private dispose(): void {
    const mse = this.mseGeneration;
    this.mseGeneration = -1;
    this.mseFallback = undefined;
    this.mseFill = undefined;
    this.mseBufferedSnapshot = '';
    this.bufferedRanges = [];
    this.bufferedTrackColor = SEEK_TRACK_COLOR;
    clearTimeout(this.mseTimer);
    this.mseTimer = -1;
    if (mse >= 0) { this.mseCommand(`resetPlayer(${mse})`).catch(() => {}); }
    this.source?.close();
    this.source = undefined;
    const player = this.player;
    this.player = undefined;
    player?.release().catch(() => {});
  }

  private async mseCommand(script: string): Promise<string> {
    return this.mseController.runJavaScript(script);
  }

  private async mseStatus(generation: number): Promise<string[]> {
    const result = await this.mseCommand(`mseStatus(${generation})`);
    const fields = result?.replace(/"/g, '').split(',');
    if (!fields || fields.length < 4 || fields.length % 2 !== 0) { throw new Error(); }
    return fields;
  }

  private updateMseBufferedTrack(fields: string[]): boolean {
    const snapshot = fields.slice(4).join(',');
    if (snapshot === this.mseBufferedSnapshot) { return false; }
    this.mseBufferedSnapshot = snapshot;
    const ranges: SonicoreBufferedRange[] = [];
    const stops: ColorStop[] = [{ color: SEEK_TRACK_COLOR, offset: 0 }];
    const duration = Math.max(1, this.durationMs);
    for (let i = 4; i < fields.length; i += 2) {
      const from = Number(fields[i]);
      const to = Number(fields[i + 1]);
      if (!Number.isFinite(from) || !Number.isFinite(to)) { continue; }
      const start = Math.max(0, from / duration);
      const end = Math.min(1, to / duration);
      if (end <= start) { continue; }
      ranges.push({ start: start, end: end });
      if (start > 0) { stops.push({ color: SEEK_TRACK_COLOR, offset: start }); }
      stops.push({ color: SEEK_BUFFER_COLOR, offset: start }, { color: SEEK_BUFFER_COLOR, offset: end });
      if (end < 1) { stops.push({ color: SEEK_TRACK_COLOR, offset: end }); }
    }
    if (stops.length === 1) {
      this.bufferedTrackColor = SEEK_TRACK_COLOR;
    } else {
      if (Number(stops[stops.length - 1].offset) < 1) { stops.push({ color: SEEK_TRACK_COLOR, offset: 1 }); }
      this.bufferedTrackColor = new LinearGradient(stops);
    }
    this.bufferedRanges = ranges;
    return true;
  }

  private async mseWait(generation: number, forBuffer: boolean): Promise<void> {
    const deadline = Date.now() + 5000;
    while (this.mseGeneration === generation && Date.now() < deadline) {
      if (forBuffer ? (await this.mseStatus(generation))[0] === '1' : this.msePageReady) { return; }
      await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 40); });
    }
    throw new Error();
  }

  private async pollMse(generation: number): Promise<void> {
    if (this.mseGeneration !== generation) { return; }
    this.mseTimer = -1;
    try {
      const fields = await this.mseStatus(generation);
      if (this.mseGeneration !== generation) { return; }
      const bufferChanged = this.updateMseBufferedTrack(fields);
      const previousPosition = this.mediaPositionMs;
      const wasReady = this.ready;
      const previous = this.mediaState;
      if (fields[1] === '1') {
        this.ready = true;
        this.loading = false;
        this.bufferSweep = false;
        this.playing = this.mseWantsPlay && fields[2] !== '3';
        this.mediaPositionMs = Number(fields[3]);
        if (!this.dragging) { this.positionMs = this.mediaPositionMs; }
        this.mediaState = fields[2] === '3' ? avSession.PlaybackState.PLAYBACK_STATE_COMPLETED :
          fields[2] === '2' ? avSession.PlaybackState.PLAYBACK_STATE_BUFFERING :
          fields[2] === '1' ? avSession.PlaybackState.PLAYBACK_STATE_PLAY :
          avSession.PlaybackState.PLAYBACK_STATE_PAUSE;
        if (fields[2] === '1') { this.recordHistory(this.trackId); }
        if (previous !== this.mediaState || !wasReady) {
          this.syncBackground(this.playing);
        }
        if (bufferChanged || previousPosition !== this.mediaPositionMs || previous !== this.mediaState || !wasReady) {
          this.publishPlayback();
        }
        if (previous !== this.mediaState || Date.now() - this.lastPositionUpdate >= 1000) {
          this.lastPositionUpdate = Date.now();
          this.syncMedia();
        }
        if (fields[2] === '3' && previous !== this.mediaState) { this.completeTrack(); }
      } else if (bufferChanged) {
        this.publishPlayback();
      }
      if (this.mseGeneration === generation) {
        this.mseFill?.(fields).catch(() => {
          if (this.mseGeneration === generation) { this.mseFallback?.(); }
        });
        this.mseTimer = setTimeout(() => { this.pollMse(generation); }, 250);
      }
    } catch (_) {
      if (this.mseGeneration === generation) { this.mseFallback?.(); }
    }
  }

  private wakeMse(): void {
    const generation = this.mseGeneration;
    if (generation < 0 || this.mseTimer < 0) { return; }
    clearTimeout(this.mseTimer);
    this.mseTimer = -1;
    this.pollMse(generation);
  }

  private bufferedAhead(fields: string[], position: number): number {
    for (let i = 0; i + 1 < fields.length; i += 2) {
      if (position >= Number(fields[i]) - 40 && position < Number(fields[i + 1])) {
        return (Number(fields[i + 1]) - position) / 1000;
      }
    }
    return 0;
  }

  private async startMse(track: SonicoreTrack, quality: SonicoreQuality, generation: number,
    resumeMs: number, autoPlay: boolean): Promise<void> {
    this.mseGeneration = generation;
    this.mseWantsPlay = autoPlay;
    try {
      await this.mseWait(generation, false);
      if (this.mseGeneration !== generation) { return; }
      const duration = track.duration;
      if (!Number.isFinite(duration) || duration <= 0) { throw new Error(); }
      const resume = Math.min(resumeMs / 1000, Math.max(0, duration - 0.05));
      const started = await this.mseCommand(`begin(${generation},${quality === 'lossless'},${resume},${autoPlay},${duration})`);
      if (this.mseGeneration !== generation) { return; }
      if (started !== 'true') { throw new Error(); }
      const source = new SonicoreAudio(this.mediaContext);
      this.source = source;
      const encoder = new util.Base64Helper();
      const address = this.serverAddress;
      const append = async (part: Uint8Array): Promise<void> => {
        await this.mseWait(generation, true);
        if (this.mseGeneration !== generation) { throw new Error(); }
        const encoded = encoder.encodeToStringSync(part);
        if (await this.mseCommand(`append(${generation},'${encoded}')`) !== 'true') { throw new Error(); }
      };
      await append(await source.init(address, track.id, quality));
      let cursor = Math.floor(resume / SONICORE_AUDIO_WINDOW_SECONDS) * SONICORE_AUDIO_WINDOW_SECONDS;
      let lastSequence = -1;
      let busy = false;
      let ended = false;
      this.mseFill = async (fields: string[]): Promise<void> => {
        if (busy || ended || this.mseGeneration !== generation) { return; }
        const position = fields[1] === '1' ? Number(fields[3]) : resume * 1000;
        const ahead = this.bufferedAhead(fields.slice(4), position);
        const initial = fields[1] !== '1';
        if (!initial && (!this.mseWantsPlay || fields[2] === '3')) { return; }
        if (fields[0] !== '1') { return; }
        if (!initial && ahead >= 5 && cursor < duration) { return; }
        busy = true;
        try {
          if (cursor < duration) {
            if (!initial) { await this.mseCommand(`trimBehind(${generation})`); }
            const chunk = await source.segment(address, track.id, quality, cursor);
            if (chunk) {
              lastSequence = await source.appendFragments(chunk, lastSequence, append);
              if (this.mseGeneration !== generation) { return; }
              cursor += SONICORE_AUDIO_WINDOW_SECONDS;
              this.progress = Math.min(1, cursor / duration);
            } else {
              cursor = duration;
            }
          }
          if (cursor >= duration) {
            if (lastSequence < 0) { throw new Error(); }
            await this.mseWait(generation, true);
            if (await this.mseCommand(`finish(${generation})`) !== 'true') { throw new Error(); }
            ended = true;
            source.close();
          }
        } finally {
          busy = false;
        }
      };
      this.pollMse(generation);
    } catch (_) {
      if (this.mseGeneration === generation) { this.mseFallback?.(); }
    }
  }

  private recordHistory(id: string): void {
    if (this.historyRecorded) { return; }
    this.historyRecorded = true;
    withSonicoreSession<Object>(this.serverAddress, (auth: SonicoreSession) => SonicoreClient.request<Object>(
      this.serverAddress, auth.token, 'user/history/add', JSON.stringify({ track_id: id, position: 0 })))
      .catch(() => {});
  }

  private completeTrack(): void {
    if (this.repeat === 2 && this.index >= 0) { this.open(this.index, false, false); }
    else if (this.repeat !== 0 || this.index + 1 < this.queue.length) { this.next(); }
  }

  private fail(generation: number, message: string): void {
    if (generation !== this.generation) { return; }
    this.generation++;
    this.dispose();
    this.loading = false;
    this.bufferSweep = false;
    this.ready = false;
    this.playing = false;
    this.mediaState = avSession.PlaybackState.PLAYBACK_STATE_ERROR;
    this.syncBackground(false);
    this.syncMedia();
    this.message = this.quality === 'standard' ? message : sonicoreString($r('app.string.retry_standard'), message);
    this.publishPlayback();
  }

  private async loadCover(id: string, revision: number): Promise<void> {
    try {
      const bytes = await SonicoreAudio.cover(this.serverAddress, id);
      if (!bytes?.byteLength || revision !== this.trackRevision) { return; }
      const source = image.createImageSource(bytes);
      try {
        const cover = await source.createPixelMap();
        if (revision === this.trackRevision) { this.coverArt = cover; this.syncMedia(true); }
        else { await cover.release(); }
      } finally {
        await source.release();
      }
    } catch (_) {}
  }

  private async refreshFavorite(): Promise<void> {
    const revision = this.trackRevision;
    const id = this.trackId;
    this.favoriteBusy = true;
    this.favoriteMessage = '';
    try {
      await this.favoriteWrite;
      if (revision !== this.trackRevision) { return; }
      const favorite = await withSonicoreSession<boolean>(this.serverAddress, (auth: SonicoreSession) =>
        SonicoreClient.isFavorite(this.serverAddress, auth.token, id));
      if (revision === this.trackRevision) { this.favorite = favorite; this.favoriteKnown = true; }
    } catch (_) {
      if (revision === this.trackRevision) { this.favoriteMessage = sonicoreString($r('app.string.err_favorite_read')); }
    } finally {
      if (revision === this.trackRevision) { this.favoriteBusy = false; }
    }
  }

  private async toggleFavorite(): Promise<void> {
    if (this.favoriteBusy || !this.trackId) { return; }
    if (!this.favoriteKnown) { await this.refreshFavorite(); return; }
    const revision = this.trackRevision;
    const id = this.trackId;
    const favorite = !this.favorite;
    this.favoriteBusy = true;
    this.favoriteMessage = '';
    const pending = withSonicoreSession<void>(this.serverAddress, (auth: SonicoreSession) =>
      SonicoreClient.setFavorite(this.serverAddress, auth.token, id, favorite));
    this.favoriteWrite = pending.catch(() => {});
    try {
      await pending;
      if (revision === this.trackRevision) { this.favorite = favorite; }
    } catch (_) {
      if (revision === this.trackRevision) {
        this.favoriteKnown = false;
        this.favoriteMessage = sonicoreString($r('app.string.err_favorite'));
      }
    } finally {
      if (revision === this.trackRevision) { this.favoriteBusy = false; }
    }
  }

  private changeQuality(quality: SonicoreQuality): void {
    if (quality === this.quality) { return; }
    this.quality = quality;
    if (this.index >= 0) { this.open(this.index, true); }
  }

  private async open(index: number, reload: boolean = false, persist: boolean = true,
    playImmediately: boolean = true, seekMs: number = -1): Promise<void> {
    const track = this.queue[index];
    if (!track || this.disposed || this.activeQueueRevision !== this.playRevision) { return; }
    if (persist && !reload && !this.onQueueIndex(index, track.id, this.activeQueueRevision)) { return; }
    if (seekMs >= 0) {
      this.resumeMs = seekMs;
      this.autoPlay = this.mseWantsPlay;
    } else if (!reload || track.id !== this.trackId) {
      this.resumeMs = 0;
      this.autoPlay = playImmediately;
      this.playbackStarted = playImmediately;
      this.historyRecorded = false;
    } else if (this.ready) {
      this.resumeMs = this.durationMs > this.positionMs ? this.positionMs : 0;
      this.autoPlay = this.playing;
    }
    const resumeMs = this.resumeMs;
    const autoPlay = this.autoPlay;
    const quality = this.quality;
    const generation = ++this.generation;
    this.dispose();
    this.index = index;
    this.title = track.title;
    this.coverId = track.cover_image_id ?? '';
    this.album = track.albums?.[0]?.title || track.album || '';
    this.artist = sonicorePerformers(track);
    if (track.id !== this.trackId) {
      this.trackId = track.id;
      this.trackRevision++;
      this.coverArt = undefined;
      this.favorite = false;
      this.favoriteKnown = false;
      if (track.cover_image_id) { this.loadCover(track.cover_image_id, this.trackRevision); }
      this.refreshFavorite();
    }
    this.positionMs = resumeMs;
    this.mediaPositionMs = resumeMs;
    this.durationMs = Number.isFinite(track.duration) ? Math.max(0, Math.round(track.duration * 1000)) : 0;
    this.progress = 0;
    this.ready = false;
    this.playing = false;
    this.dragging = false;
    this.loading = true;
    this.message = '';
    this.publishPlayback();
    this.mediaContext = this.mediaContext ?? this.getUIContext().getHostContext() as common.UIAbilityContext | undefined;
    this.mediaState = avSession.PlaybackState.PLAYBACK_STATE_BUFFERING;
    this.syncBackground(false);
    this.syncMedia(true);
    this.mseFallback = () => {
      const position = this.ready ? this.mediaPositionMs : resumeMs;
      const wantsPlay = this.mseWantsPlay;
      const fallbackGeneration = ++this.generation;
      this.dispose();
      this.ready = false;
      this.playing = false;
      this.loading = true;
      this.progress = 0;
      this.mediaState = avSession.PlaybackState.PLAYBACK_STATE_BUFFERING;
      this.syncBackground(false);
      this.syncMedia();
      this.publishPlayback();
      this.openNative(track, quality, fallbackGeneration, position, wantsPlay);
    };
    await this.startMse(track, quality, generation, resumeMs, autoPlay);
  }

  private async openNative(track: SonicoreTrack, quality: SonicoreQuality, generation: number,
    resumeMs: number, autoPlay: boolean): Promise<void> {
    const codec = quality === 'lossless' ? 'FLAC/MP4' : 'AAC/MP4';
    try {
      const source = new SonicoreAudio(this.mediaContext);
      this.source = source;
      const bytes = await source.load(this.serverAddress, track, quality, (ratio: number) => {
        if (generation === this.generation) { this.progress = ratio; }
      }).finally(() => {
        source.close();
        if (this.source === source) { this.source = undefined; }
      });
      if (generation !== this.generation) { return; }
      const player = await media.createAVPlayer();
      if (generation !== this.generation) { await player.release(); return; }
      this.player = player;
      player.on('stateChange', (state: media.AVPlayerState) => {
        if (this.player !== player) { return; }
        this.playing = state === 'playing';
        if (state === 'playing') {
          this.mediaState = avSession.PlaybackState.PLAYBACK_STATE_PLAY;
        } else if (state === 'prepared' || state === 'paused') {
          this.mediaState = avSession.PlaybackState.PLAYBACK_STATE_PAUSE;
        } else if (state === 'completed') {
          this.mediaState = avSession.PlaybackState.PLAYBACK_STATE_COMPLETED;
          this.positionMs = this.durationMs;
          this.mediaPositionMs = this.durationMs;
        } else if (state === 'stopped') {
          this.mediaState = avSession.PlaybackState.PLAYBACK_STATE_STOP;
          this.ready = false;
          this.bufferedTrackColor = SEEK_TRACK_COLOR;
          this.bufferedRanges = [];
        }
        if (state !== 'initialized') {
          this.syncMedia(state === 'prepared');
          this.syncBackground(this.playing);
        }
        if (state === 'initialized') {
          player.prepare().catch(() => { this.fail(generation, sonicoreString($r('app.string.err_codec_parse'), codec)); });
        } else if (state === 'prepared') {
          this.durationMs = player.duration > 0 ? player.duration : Math.round(track.duration * 1000);
          this.bufferedTrackColor = SEEK_BUFFER_COLOR;
          this.bufferedRanges = [{ start: 0, end: 1 }];
          player.loop = this.repeat === 2;
          this.ready = true;
          this.loading = false;
          this.bufferSweep = false;
          if (resumeMs > 0) { player.seek(Math.min(resumeMs, Math.max(0, this.durationMs - 1))); }
          if (autoPlay) {
            player.play().catch(() => { this.fail(generation, sonicoreString($r('app.string.err_codec_play'), codec)); });
          }
        } else if (state === 'playing') {
          this.recordHistory(track.id);
        } else if (state === 'completed') {
          this.completeTrack();
        }
        if (this.player === player) { this.publishPlayback(); }
      });
      player.on('timeUpdate', (time: number) => {
        if (this.player !== player) { return; }
        this.mediaPositionMs = time;
        if (!this.dragging) { this.positionMs = time; }
        this.publishPlayback();
        const now = Date.now();
        if (now - this.lastPositionUpdate >= 1000) {
          this.lastPositionUpdate = now;
          this.syncMedia();
        }
      });
      player.on('seekDone', (time: number) => {
        if (this.player !== player) { return; }
        this.mediaPositionMs = time;
        if (!this.dragging) { this.positionMs = time; }
        this.publishPlayback();
        this.syncMedia();
      });
      player.on('error', () => { this.fail(generation, sonicoreString($r('app.string.err_codec_play'), codec)); });
      player.dataSrc = {
        fileSize: bytes.byteLength,
        callback: (buffer: ArrayBuffer, length: number, pos?: number): number => {
          const start = pos ?? 0;
          if (!Number.isInteger(start) || start < 0) { return -2; }
          if (start >= bytes.byteLength) { return -1; }
          const count = Math.min(length, buffer.byteLength, bytes.byteLength - start);
          new Uint8Array(buffer).set(bytes.subarray(start, start + count));
          return count;
        }
      };
    } catch (error) {
      this.fail(generation, error instanceof Error ? error.message : sonicoreString($r('app.string.err_track')));
    }
  }

  private previous(): void {
    this.stepQueue(-1);
  }

  private next(): void {
    this.stepQueue(1);
  }

  private stepQueue(direction: number): void {
    const count = this.queue.length;
    if (!count) { return; }
    if (this.index < 0) {
      if (direction > 0) { this.open(this.repeat === 3 ? this.shuffleOrder[0] ?? 0 : 0); }
      return;
    }
    if (this.repeat === 3 && this.shuffleOrder.length === count) {
      const position = this.shuffleOrder[this.shuffleIndex] === this.index ? this.shuffleIndex :
        this.shuffleOrder.indexOf(this.index);
      this.open(this.shuffleOrder[(position + direction + count) % count]);
    } else {
      this.open((this.index + direction + count) % count);
    }
  }

  private seekTo(time: number): void {
    if (!this.ready || !Number.isFinite(time)) { return; }
    const target = Math.round(Math.min(this.durationMs, Math.max(0, time)));
    const mse = this.mseGeneration;
    if (mse >= 0) {
      const probe = Math.min(target, Math.max(0, this.durationMs - 50));
      if (this.bufferedAhead(this.mseBufferedSnapshot.split(','), probe) <= 0) {
        this.open(this.index, true, false, this.mseWantsPlay, target);
        return;
      }
      this.mseCommand(`seek(${mse},${target / 1000})`).then(() => { this.wakeMse(); }).catch(() => {
        if (this.mseGeneration === mse) { this.mseFallback?.(); }
      });
      return;
    }
    try {
      this.player?.seek(target);
    } catch (_) {}
  }

  private async setPlaying(playing: boolean): Promise<void> {
    const player = this.player;
    const generation = this.generation;
    const mse = this.mseGeneration;
    if ((!player && mse < 0) || !this.ready || this.activeQueueRevision !== this.playRevision ||
      (mse >= 0 ? this.mseWantsPlay === playing && this.playing === playing : this.playing === playing)) { return; }
    if (playing && !this.playbackStarted) {
      this.playbackStarted = true;
      this.publishPlayback();
    }
    if (mse >= 0) {
      if (playing && this.mediaState === avSession.PlaybackState.PLAYBACK_STATE_COMPLETED) {
        this.open(this.index, false, false);
        return;
      }
      this.mseWantsPlay = playing;
      await this.mseCommand(`play(${mse},${playing})`).catch(() => {
        if (this.mseGeneration === mse) { this.mseFallback?.(); }
      });
      this.wakeMse();
      return;
    }
    if (!player) { return; }
    try {
      if (this.playing) {
        await player.pause();
      } else if (player.state === 'completed') {
        this.open(this.index, false, false);
      } else {
        await player.play();
      }
    } catch (_) { this.fail(generation, sonicoreString($r('app.string.err_play_state'))); }
  }

  private clock(ms: number): string {
    const seconds = Math.floor(Math.max(0, ms) / 1000);
    return `${Math.floor(seconds / 60)}:${(seconds % 60).toString().padStart(2, '0')}`;
  }

  private pickPlaylist(): void {
    if (!this.trackId || this.playlistShown) { return; }
    this.playlistTrackIds = [this.trackId];
    this.playlistShown = true;
  }

  @Builder
  private playlistPicker() {
    SonicorePlaylistPicker({ serverAddress: this.serverAddress, trackIds: this.playlistTrackIds,
      onDone: () => { this.playlistShown = false; } })
  }

  private qualityIcon(quality: SonicoreQuality): Resource {
    return quality === 'lossless' ? $r('app.media.player_quality_lossless') :
      quality === 'high' ? $r('app.media.player_quality_high') : $r('app.media.player_quality_standard');
  }

  private qualityLabel(quality: SonicoreQuality): Resource {
    return quality === 'lossless' ? $r('app.string.lossless') :
      quality === 'high' ? $r('app.string.high_quality') : $r('app.string.standard');
  }

  @Builder
  private qualityOption(option: SonicoreQuality) {
    Button() {
      Row({ space: 10 }) {
        Image(this.qualityIcon(option)).width(20).height(20)
        Text(this.qualityLabel(option)).fontSize(16).fontColor('#14251F')
          .fontWeight(this.quality === option ? FontWeight.Bold : FontWeight.Normal)
      }.width('100%').padding({ left: 14, right: 14 })
    }.width('100%').height(44).backgroundColor(this.quality === option ? '#D1E8DD' : Color.Transparent)
      .onClick(() => {
        this.qualityShown = false;
        this.changeQuality(option);
      })
  }

  @Builder
  private qualityPicker() {
    Column({ space: 4 }) {
      this.qualityOption('standard')
      this.qualityOption('high')
      this.qualityOption('lossless')
    }.width('100%').padding({ left: 18, right: 18, top: 8, bottom: 16 })
  }

  private queueLabel(): Resource {
    return this.queue.length ? $r('app.string.queue_count', this.queue.length) : $r('app.string.empty_queue');
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Web({ src: $rawfile('sonicore_mse.html'), controller: this.mseController })
        .width(1).height(1).position({ x: 0, y: 0 }).opacity(0).hitTestBehavior(HitTestMode.None)
        .javaScriptAccess(true).blockNetwork(true).fileAccess(false).mediaPlayGestureAccess(false)
        .onLoadIntercept((event: OnLoadInterceptEvent) =>
          event.data.isMainFrame() && event.data.getRequestUrl() !== MSE_PAGE)
        .onPageEnd((event: OnPageEndEvent) => { this.msePageReady = event.url === MSE_PAGE; })
        .onRenderExited(() => {
          this.msePageReady = false;
          this.mseFallback?.();
        })
      Column({ space: 12 }) {
      Row() {
        Button() {
          Image($r('app.media.library_menu')).width(24).height(24)
        }.width(40).height(32).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText($r('app.string.settings')).onClick(() => { this.onOpenSettings(); })
      }.width('100%').padding({ left: 18 })
      Stack() {
        if (this.coverArt) {
          Image(this.coverArt).width('50%').aspectRatio(1).constraintSize({ maxWidth: 360, maxHeight: '100%' })
            .objectFit(ImageFit.Cover).borderRadius(16)
        } else {
          Stack() {
            Image($r('app.media.nav_songs')).width('32%').aspectRatio(1)
          }.width('50%').aspectRatio(1).constraintSize({ maxWidth: 360, maxHeight: '100%' })
            .backgroundColor('#D1E8DD').borderRadius(16)
        }
      }.width('100%').layoutWeight(1)
         Column() {
          Row({ space: 6 }) {
            Column({ space: 4 }) {
              Text(this.title ? this.title : $r('app.string.no_played_track'))
                .fontSize(22).fontColor('#14251F')
                .fontWeight(FontWeight.Bold).maxLines(1).width('100%')
                .textOverflow({ overflow: TextOverflow.MARQUEE })
              if (this.artist || this.album) {
                Text(this.artist && this.album ? `${this.artist} \u00b7 ${this.album}` : this.artist || this.album)
                  .fontSize(14).fontColor('#52665D').maxLines(1).width('100%')
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              if (this.trackId) {
               Button() {
                 Image(this.favoriteKnown && this.favorite ? $r('app.media.menu_favorite_filled') :
                   $r('app.media.menu_favorite')).width(22).height(22)
               }.width(44).height(44).backgroundColor(Color.Transparent)
                 .accessibilityText(!this.favoriteKnown ? $r('app.string.check_favorite') :
                   this.favorite ? $r('app.string.unfavorite') : $r('app.string.favorite'))
                 .enabled(!this.favoriteBusy).onClick(() => { this.toggleFavorite(); })
               Button() {
                 Image($r('app.media.menu_playlist')).width(22).height(22)
               }.width(44).height(44).backgroundColor(Color.Transparent)
                 .accessibilityText($r('app.string.add_playlist')).enabled(!this.playlistShown)
                 .onClick(() => { this.pickPlaylist(); })
             }
          }.width('100%')
          if (this.loading) {
            Stack({ alignContent: Alignment.Start }) {
              Row().width('30%').height('100%')
                .linearGradient({ direction: GradientDirection.Right,
                  colors: [[Color.Transparent, 0], ['#E622C55E', 0.5], [Color.Transparent, 1]] })
                .translate({ x: this.bufferSweep ? '334%' : '-100%' })
                .onAppear(() => {
                  if (!this.loading || this.disposed) { return; }
                  this.getUIContext().animateTo({ duration: 1100, curve: Curve.EaseInOut, iterations: -1 }, () => {
                    this.bufferSweep = true;
                  });
                })
            }.width('100%').height(3).borderRadius(2).clip(true).backgroundColor('#CADAD1')
               .margin({ top: 5, bottom: 4 })
          } else {
            Slider({ value: this.positionMs, min: 0, max: Math.max(1, this.durationMs), step: 1 })
               .enabled(this.ready).width('100%').height(12).trackThickness(3).blockSize({ width: 9, height: 9 })
              .selectedColor('#13654C').trackColor(this.bufferedTrackColor).blockColor('#13654C')
              .accessibilityText($r('app.string.play_progress'))
              .onChange((value: number, mode: SliderChangeMode) => {
                this.positionMs = value;
                this.dragging = mode === SliderChangeMode.Begin || mode === SliderChangeMode.Moving;
                if (!this.dragging) { this.seekTo(value); }
              })
          }
          Stack() {
            Row() {
              Text(this.clock(this.positionMs)).fontSize(13).fontColor('#52665D')
              Text(this.clock(this.durationMs)).fontSize(13).fontColor('#52665D')
            }.width('100%').justifyContent(FlexAlign.SpaceBetween)
            Button() {
              Row({ space: 4 }) {
                 Image(this.qualityIcon(this.quality)).width(12).height(12)
                Text(this.qualityLabel(this.quality)).fontSize(13).fontColor('#52665D')
              }
             }.height(18).padding({ left: 8, right: 8, top: 0, bottom: 0 }).backgroundColor(Color.Transparent)
              .accessibilityText(this.qualityLabel(this.quality)).onClick(() => { this.qualityShown = true; })
              .bindSheet($$this.qualityShown, this.qualityPicker(), {
                preferType: SheetType.BOTTOM, width: '100%', height: SheetSize.FIT_CONTENT, showClose: false
              })
          }.width('100%')
          Row() {
            Button() {
              Image(this.repeat === 2 ? $r('app.media.player_repeat_one') : $r('app.media.player_repeat'))
                .width(22).height(22).opacity(this.repeat === 0 ? 0.55 : 1)
            }.width(44).height(44).backgroundColor(Color.Transparent)
              .accessibilityText(this.repeat === 0 ? $r('app.string.play_in_order') :
                this.repeat === 1 ? $r('app.string.repeat_all') : $r('app.string.repeat_one'))
              .onClick(() => {
                 this.cycleQueueMode();
              })
            Button() {
               Image($r('app.media.player_skip')).width(29).height(29).rotate({ angle: 180 })
            }.width(44).height(44).backgroundColor(Color.Transparent).accessibilityText($r('app.string.previous_track'))
              .enabled(this.index > 0 || (this.index === 0 && this.repeat === 1)).onClick(() => { this.previous(); })
             Button() {
                Image(this.playing ? $r('app.media.player_pause') : $r('app.media.player_play')).width(32).height(32)
                 .fillColor('#13654C')
             }.width(44).height(44).padding(0).backgroundColor(Color.Transparent)
              .accessibilityText(this.playing ? $r('app.string.pause') : $r('app.string.play'))
              .enabled(this.ready).onClick(() => { this.setPlaying(!this.playing); })
            Button() {
               Image($r('app.media.player_skip')).width(29).height(29)
            }.width(44).height(44).backgroundColor(Color.Transparent).accessibilityText($r('app.string.next_track'))
               .enabled(this.queue.length > 0 && (this.index + 1 < this.queue.length || this.repeat === 1))
              .onClick(() => { this.next(); })
            Button() {
              Image($r('app.media.player_queue')).width(22).height(22)
            }.width(44).height(44).backgroundColor(Color.Transparent).accessibilityText(this.queueLabel())
               .onClick(() => { this.onOpenQueue(); })
           }.width('100%').margin({ top: 10 }).justifyContent(FlexAlign.SpaceBetween)
          if (this.message) {
            Text(this.message).fontColor('#A42121')
            Button($r('app.string.retry')).onClick(() => { this.open(this.index, true); })
          }
           if (this.index >= 0 && this.favoriteMessage) { Text(this.favoriteMessage).fontColor('#A42121') }
        }.width('100%').constraintSize({ maxWidth: 520 }).padding({ left: 18, right: 18 })
    }.width('100%').height('100%').padding({ top: 10, bottom: 24 })
      .visibility(this.showPlayerControls ? Visibility.Visible : Visibility.None)
      .bindSheet($$this.playlistShown, this.playlistPicker(), {
        preferType: SheetType.BOTTOM, width: '100%', height: SheetSize.MEDIUM, showClose: true
      })
    }.width(this.showPlayerControls ? '100%' : 1).height(this.showPlayerControls ? '100%' : 1)
      .hitTestBehavior(this.showPlayerControls ? HitTestMode.Default : HitTestMode.None)
  }
}
