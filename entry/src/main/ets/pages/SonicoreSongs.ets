import { SonicoreClient, SonicoreProfile, SonicoreQueuePayload, SonicoreQueueResponse, SonicoreQueueWriteResult, SonicoreSession,
  SonicoreTrack } from '../server/SonicoreClient';
import { renewSonicoreMediaSession, signOut, sonicoreSessions, watchSonicoreSessions,
  withSonicoreSession } from '../server/SonicoreSessions';
import { SonicoreRealtime } from '../server/SonicoreRealtime';
import { SonicoreLibrary } from './SonicoreLibrary';
import { SonicoreBufferedRange, SonicorePlaybackControls, SonicorePlaybackSnapshot, SonicorePlayer } from './SonicorePlayer';
import { SonicoreArtwork, SonicoreTrackList } from './SonicoreTrackList';
import { SonicoreUser } from './SonicoreUser';
import { sonicoreString } from '../SonicoreStrings';
import { i18n } from '@kit.LocalizationKit';
import { DEFAULT_AUDIO_CACHE_MB, SonicoreAudioCache } from '../server/SonicoreAudioCache';
import { isSonicoreAdmin } from '../server/SonicoreAdmin';

interface SonicoreQueueConflictPreview {
  label: Resource;
  tracks: SonicoreTrack[];
}

@Component
export struct SonicoreSongs {
  @Prop @Watch('startQueue') serverAddress: string = '';
  registerBackHandler: (handler: () => boolean) => void = () => {};
  registerStopHandler: (handler: () => void) => void = () => {};
  onManageServers: () => void = () => {};
  onServerAdmin: () => void = () => {};
  onSignedOut: () => void = () => {};
  @State private selectedTab: number = 0;
  @State private queue: SonicoreTrack[] = [];
  @State private playRequest: number = -1;
  @State private playRevision: number = 0;
  @State private playOnRequest: boolean = false;
  @State private preservePlayback: boolean = false;
  @State private queueRefreshError: string = '';
  @State private queueConflict: boolean = false;
  @State private conflictBusy: boolean = false;
  @State private remoteQueue: SonicoreQueueResponse | undefined = undefined;
  private queueDirty: boolean = false;
  @State private targetRevision: number = -1;
  @State private queueShown: boolean = false;
  @State private queuePage: boolean = false;
  @State private queueLimit: number = 20;
  private handleQueueSelectionBack?: () => boolean;
  @StorageLink('sonicoreRealtimeForeground') @Watch('foregroundChanged') private realtimeForeground: boolean = true;
  @State private playback: SonicorePlaybackSnapshot = new SonicorePlaybackSnapshot();
  @Provide private sonicorePlayingTrackId: string = '';
  @Provide private sonicoreTrackAnimating: boolean = false;
  @State private miniPulse: boolean = false;
  @State private queueMode: string = 'normal';
  @State private shuffleOrder: number[] = [];
  @State private queueShuffleIndex: number = 0;
  @State private signingOut: boolean = false;
  @State private signOutError: string = '';
  @State private settingsDrawerShown: boolean = false;
  @State private settingsSheetShown: boolean = false;
  @State private settingsSection: string = '';
  @State private drawerClosing: boolean = false;
  @State private serverAdminAvailable: boolean = false;
  @State private languageStatus: number = 0;
  @State private languageDraft: string = 'default';
  @State private audioCacheLimit: string = `${DEFAULT_AUDIO_CACHE_MB}`;
  @State private audioCacheUsage: string = '';
  @State private audioCachePercent: number = 0;
  @State private audioCacheBusy: boolean = false;
  @State private audioCacheError: boolean = false;
  private tabHistory: number[] = [];
  private homeDisposed: boolean = false;
  private queueReady: boolean = false;
  private queueWrite: Promise<void> = Promise.resolve();
  @State private queueIndex: number = 0;
  private playbackControls?: SonicorePlaybackControls;
  private queueEpoch: number = 0;
  private queueReplacement: number = 0;
  private queueUser: string = '';
  private queueRead?: Promise<void>;
  private realtime: SonicoreRealtime = new SonicoreRealtime();
  private unwatchSession?: () => void;
  private serverRevision: number = -1;
  private writeGeneration: number = 0;
  private writeSequence: number = 0;
  private syncPending: boolean = false;
  private syncRunning: boolean = false;
  private syncTimer: number = -1;
  private mediaRenewTimer: number = -1;
  private mediaRenewPending: boolean = false;
  private handleLibraryBack: () => boolean = () => false;
  private handleUserBack: () => boolean = () => false;

  aboutToAppear(): void {
    this.homeDisposed = false;
    this.unwatchSession = watchSonicoreSessions((address: string): void => {
      if (address !== this.serverAddress) { return; }
      this.serverAdminAvailable = false;
      const user = sonicoreSessions.get(address)?.user_id;
      if (!this.signingOut && user && this.queueUser && user !== this.queueUser) { this.startQueue(); }
      else { this.updateRealtime(); }
      this.updateMediaRenewal();
    });
    this.registerBackHandler((): boolean => this.back());
    this.registerStopHandler((): void => { this.stopHome(); });
    this.startQueue();
  }

  aboutToDisappear(): void {
    this.stopHome();
  }

  private stopHome(): void {
    if (this.homeDisposed) { return; }
    this.homeDisposed = true;
    this.unwatchSession?.();
    this.realtime.stop();
    this.updateMediaRenewal();
    clearTimeout(this.syncTimer);
    this.syncPending = false;
    this.queueEpoch++;
    this.playbackControls?.stop();
    this.registerBackHandler((): boolean => false);
  }

  private selectTab(index: number): void {
    if (this.selectedTab === index) { return; }
    this.tabHistory.push(this.selectedTab);
    this.selectedTab = index;
  }

  private play(tracks: SonicoreTrack[], trackId: string): void {
    const seen = new Set<string>();
    const unique = tracks.filter((track: SonicoreTrack): boolean => {
      if (seen.has(track.id)) { return false; }
      seen.add(track.id);
      return true;
    });
    const index = unique.findIndex((track: SonicoreTrack): boolean => track.id === trackId);
    if (index < 0 || this.homeDisposed || this.signingOut || this.conflictBusy) { return; }
    this.queueReplacement++;
    this.queue = unique;
    this.queueReady = true;
    this.shuffleOrder = this.queueMode === 'shuffle' ? this.shuffledIndices() : [];
    this.queueShuffleIndex = 0;
    this.queueIndex = index;
    this.queueShuffleIndex = Math.max(0, this.shuffleOrder.indexOf(index));
    this.playRequest = this.queueIndex;
    this.playOnRequest = true;
    this.preservePlayback = false;
    this.playRevision++;
    this.sonicorePlayingTrackId = this.queue[this.queueIndex]?.id ?? '';
    this.sonicoreTrackAnimating = true;
    this.saveQueue().catch(() => {});
  }

  private updatePlayback(snapshot: SonicorePlaybackSnapshot, revision: number): void {
    if (this.homeDisposed || revision !== this.playRevision) { return; }
    const wasPlaying = this.playback.actuallyPlaying;
    this.playback = snapshot;
    this.sonicorePlayingTrackId = snapshot.trackId;
    this.sonicoreTrackAnimating = snapshot.loading || snapshot.actuallyPlaying;
    if (wasPlaying !== snapshot.actuallyPlaying) { this.updateMediaRenewal(); }
  }

  private startQueue(): void {
    if (this.homeDisposed) { return; }
    this.realtime.stop();
    clearTimeout(this.syncTimer);
    this.syncPending = false;
    this.serverRevision = -1;
    this.targetRevision = -1;
    this.queueDirty = false;
    this.queueConflict = false;
    this.conflictBusy = false;
    this.remoteQueue = undefined;
    this.queueEpoch++;
    this.queueRead = undefined;
    this.queueRefreshError = '';
    this.queueReady = false;
    this.queueUser = sonicoreSessions.get(this.serverAddress)?.user_id ?? '';
    this.queue = [];
    this.queueIndex = 0;
    this.queueMode = 'normal';
    this.shuffleOrder = [];
    this.queueShuffleIndex = 0;
    this.playRequest = -1;
    this.playOnRequest = false;
    this.preservePlayback = false;
    this.playRevision++;
    this.queueShown = false;
    this.queuePage = false;
    this.updatePlayback(new SonicorePlaybackSnapshot(), this.playRevision);
    if (this.serverAddress && !this.homeDisposed) { this.readQueue().catch(() => {}); }
    this.updateRealtime();
    this.updateMediaRenewal(true);
  }

  private foregroundChanged(): void {
    this.updateRealtime();
    this.updateMediaRenewal(this.realtimeForeground);
  }

  private canRenewMedia(): boolean {
    return !this.homeDisposed && !this.signingOut && (this.realtimeForeground || this.playback.actuallyPlaying) &&
      sonicoreSessions.has(this.serverAddress);
  }

  private updateMediaRenewal(immediate: boolean = false): void {
    if (!this.canRenewMedia() || immediate) {
      clearInterval(this.mediaRenewTimer);
      this.mediaRenewTimer = -1;
    }
    if (this.mediaRenewTimer >= 0 || !this.canRenewMedia()) { return; }
    this.mediaRenewTimer = setInterval((): void => { this.renewMedia(); }, 60000);
    this.renewMedia();
  }

  private renewMedia(): void {
    if (this.mediaRenewPending || !this.canRenewMedia()) { return; }
    this.mediaRenewPending = true;
    renewSonicoreMediaSession(this.serverAddress).catch((): void => {}).finally((): void => {
      this.mediaRenewPending = false;
    });
  }

  private updateRealtime(): void {
    const auth = sonicoreSessions.get(this.serverAddress);
    if (this.homeDisposed || this.signingOut || !this.realtimeForeground || !auth ||
      (this.queueUser && auth.user_id !== this.queueUser)) {
      this.realtime.stop();
      clearTimeout(this.syncTimer);
      return;
    }
    const epoch = this.queueEpoch;
    this.realtime.update(this.serverAddress, auth.session_token, (revision?: number): void => {
      if (this.homeDisposed || epoch !== this.queueEpoch) { return; }
      if (revision === undefined || revision > (this.remoteQueue?.revision ?? this.serverRevision)) {
        if (revision !== undefined) { this.targetRevision = Math.max(this.targetRevision, revision); }
        this.scheduleQueueSync();
      }
    });
  }

  private scheduleQueueSync(): void {
    this.syncPending = true;
    if (this.syncRunning || this.homeDisposed || this.signingOut || !this.realtimeForeground) { return; }
    clearTimeout(this.syncTimer);
    this.syncTimer = setTimeout(() => { this.syncQueue(); }, 250);
  }

  private async syncQueue(): Promise<void> {
    if (!this.syncPending || this.syncRunning || this.homeDisposed || this.signingOut || !this.realtimeForeground ||
      !sonicoreSessions.has(this.serverAddress)) { return; }
    this.syncRunning = true;
    this.syncPending = false;
    const epoch = this.queueEpoch;
    try {
      await this.queueRead?.catch(() => {});
      if (epoch !== this.queueEpoch) { return; }
      const write = this.queueWrite;
      await this.readQueue(true);
      if (write !== this.queueWrite) { this.syncPending = true; }
    } catch (_) {
      if (epoch === this.queueEpoch && sonicoreSessions.has(this.serverAddress)) {
        if (this.queueConflict) { this.queueRefreshError = sonicoreString($r('app.string.err_queue_refresh')); }
        this.syncRunning = false;
        this.syncPending = true;
        clearTimeout(this.syncTimer);
        if (this.realtimeForeground) { this.syncTimer = setTimeout(() => { this.syncQueue(); }, 3000); }
        return;
      }
    } finally {
      if (this.syncRunning) {
        this.syncRunning = false;
        if (this.syncPending) { this.scheduleQueueSync(); }
      }
    }
  }

  private requireQueueSession(address: string, epoch: number, auth?: SonicoreSession): void {
    const current = sonicoreSessions.get(address);
    if (this.homeDisposed || this.signingOut || this.serverAddress !== address || epoch !== this.queueEpoch ||
      (this.queueUser && current?.user_id !== this.queueUser) || (auth && current?.user_id !== auth.user_id)) {
      throw new Error(sonicoreString($r('app.string.err_expired')));
    }
    if (auth) { this.queueUser = auth.user_id; }
  }

  private readQueue(refresh: boolean = false): Promise<void> {
    if (this.queueRead) { return this.queueRead; }
    const address = this.serverAddress;
    const epoch = this.queueEpoch;
    const write = this.queueWrite;
    const pending = write.then(async (): Promise<void> => {
      try {
        this.requireQueueSession(address, epoch);
        if (write !== this.queueWrite || (!refresh && this.queueReady)) { return; }
        const restored = await withSonicoreSession<SonicoreQueueResponse>(address, (auth: SonicoreSession) => {
          this.requireQueueSession(address, epoch, auth);
          return SonicoreClient.getQueue(address, auth.token);
        });
        this.requireQueueSession(address, epoch);
        if (write !== this.queueWrite || (!refresh && this.queueReady)) { return; }
        if (restored.revision < this.targetRevision) { throw new Error(sonicoreString($r('app.string.err_queue_refresh'))); }
        if (this.queueDirty) {
          if ((this.queueConflict || restored.revision > this.serverRevision) &&
            restored.revision > (this.remoteQueue?.revision ?? -1)) {
            this.showQueueConflict(restored);
          }
          return;
        }
        if (this.queueReady && restored.revision <= this.serverRevision) { return; }
        this.applyQueue(restored);
      } finally {
        if (epoch === this.queueEpoch) { this.queueRead = undefined; }
      }
    });
    this.queueRead = pending;
    return pending;
  }

  private applyQueue(restored: SonicoreQueueResponse): void {
    this.serverRevision = restored.revision;
    this.queueRefreshError = '';
    const currentId = this.queueReady ? this.queue[this.queueIndex]?.id ?? this.playback.trackId : undefined;
    const keepDetached = this.queueReady && !!this.playback.trackId && this.playback.started &&
      this.playback.trackId === currentId;
    this.queue = restored.tracks;
    const retained = currentId === undefined ? -1 :
      this.queue.findIndex((track: SonicoreTrack): boolean => track.id === currentId);
    const index = restored.queue_idx ?? 0;
    this.queueIndex = retained >= 0 ? retained : keepDetached ? -1 :
      Number.isInteger(index) && index >= 0 && index < this.queue.length ? index : 0;
    const mode = restored.mode;
    this.queueMode = mode === 'all' || mode === 'one' || mode === 'shuffle' ? mode : 'normal';
    const order = restored.shuffle_order;
    if (this.queueMode === 'shuffle') {
      this.shuffleOrder = Array.isArray(order) && order.length === this.queue.length &&
        new Set<number>(order).size === order.length && order.every((i: number): boolean =>
          Number.isInteger(i) && i >= 0 && i < this.queue.length) ? order.slice() : this.shuffledIndices();
      const restoredPosition = restored.shuffle_idx ?? 0;
      this.queueShuffleIndex = this.shuffleOrder[restoredPosition] === this.queueIndex ? restoredPosition :
        Math.max(0, this.shuffleOrder.indexOf(this.queueIndex));
    } else {
      this.shuffleOrder = [];
      this.queueShuffleIndex = 0;
    }
    this.queueReady = true;
    this.playRequest = this.queue.length ? this.queueIndex : -1;
    this.playOnRequest = false;
    this.preservePlayback = retained >= 0 || keepDetached;
    this.playRevision++;
  }

  private async appendTracks(tracks: SonicoreTrack[]): Promise<number> {
    if (!tracks.length) { return 0; }
    const address = this.serverAddress;
    const epoch = this.queueEpoch;
    const replacement = this.queueReplacement;
    this.requireQueueSession(address, epoch);
    if (this.conflictBusy) { throw new Error(sonicoreString($r('app.string.err_request'))); }
    if (!this.queueReady) { await this.readQueue(); }
    this.requireQueueSession(address, epoch);
    if (replacement !== this.queueReplacement || this.conflictBusy) {
      throw new Error(sonicoreString($r('app.string.err_request')));
    }
    const ids = new Set<string>(this.queue.map((track: SonicoreTrack): string => track.id));
    const added: SonicoreTrack[] = [];
    for (const track of tracks) {
      if (!ids.has(track.id)) {
        ids.add(track.id);
        added.push(track);
      }
    }
    if (!added.length) { return 0; }
    this.queue = this.queue.concat(added);
    if (this.queueMode === 'shuffle') { this.resetShuffle(this.queueShuffleIndex); }
    await this.saveQueue();
    this.requireQueueSession(address, epoch);
    return added.length;
  }

  private shuffledIndices(): number[] {
    const order: number[] = [];
    for (let i = 0; i < this.queue.length; i++) { order.push(i); }
    for (let i = order.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1));
      const item = order[i];
      order[i] = order[j];
      order[j] = item;
    }
    return order;
  }

  private resetShuffle(position: number): void {
    const order = this.shuffledIndices();
    const current = order.indexOf(this.queueIndex);
    if (current >= 0 && position >= 0 && position < order.length) {
      order[current] = order[position];
      order[position] = this.queueIndex;
    }
    this.shuffleOrder = order;
    this.queueShuffleIndex = Math.max(0, order.indexOf(this.queueIndex));
  }

  private selectQueueIndex(index: number, id: string, revision: number): boolean {
    if (!this.queueReady || this.homeDisposed || this.signingOut || this.conflictBusy || revision !== this.playRevision ||
      this.queue[index]?.id !== id) { return false; }
    this.queueIndex = index;
    this.playRequest = index;
    this.queueShuffleIndex = Math.max(0, this.shuffleOrder.indexOf(index));
    this.saveQueue().catch(() => {});
    return true;
  }

  private changeQueueMode(mode: string, revision: number): boolean {
    if (!this.queueReady || this.homeDisposed || this.signingOut || this.conflictBusy ||
      revision !== this.playRevision) { return false; }
    this.queueMode = mode;
    if (mode === 'shuffle') {
      this.shuffleOrder = this.shuffledIndices();
      this.queueShuffleIndex = Math.max(0, this.shuffleOrder.indexOf(this.queueIndex));
    } else {
      this.shuffleOrder = [];
      this.queueShuffleIndex = 0;
    }
    this.saveQueue().catch(() => {});
    return true;
  }

  private showQueueConflict(remote?: SonicoreQueueResponse): void {
    this.writeGeneration++;
    this.queueConflict = true;
    this.remoteQueue = remote;
    this.queueRefreshError = '';
    this.queueShown = false;
  }

  private async reloadQueueConflict(): Promise<void> {
    const epoch = this.queueEpoch;
    this.queueRefreshError = '';
    try {
      await this.readQueue(true);
    } catch (_) {
      if (epoch === this.queueEpoch) { this.queueRefreshError = sonicoreString($r('app.string.err_queue_refresh')); }
    }
  }

  private async resolveQueueConflict(keepLocal: boolean): Promise<void> {
    const displayed = this.remoteQueue;
    if (this.conflictBusy || !this.queueConflict || !displayed || displayed.revision < this.targetRevision) { return; }
    const address = this.serverAddress;
    const epoch = this.queueEpoch;
    const revision = displayed.revision;
    this.conflictBusy = true;
    this.queueRefreshError = '';
    try {
      if (keepLocal) {
        await this.saveQueue(revision);
        return;
      }
      const fresh = await withSonicoreSession<SonicoreQueueResponse>(address, (auth: SonicoreSession) => {
        this.requireQueueSession(address, epoch, auth);
        return SonicoreClient.getQueue(address, auth.token);
      });
      this.requireQueueSession(address, epoch);
      if (fresh.revision < Math.max(revision, this.targetRevision, this.remoteQueue?.revision ?? revision)) {
        this.scheduleQueueSync();
        return;
      }
      if (fresh.revision !== revision) {
        this.showQueueConflict(fresh);
        return;
      }
      this.queueDirty = false;
      this.queueConflict = false;
      this.remoteQueue = undefined;
      this.queueReplacement++;
      this.applyQueue(fresh);
    } catch (_) {
      if (epoch === this.queueEpoch) { this.queueRefreshError = sonicoreString($r('app.string.err_queue_refresh')); }
    } finally {
      if (epoch === this.queueEpoch) { this.conflictBusy = false; }
    }
  }

  private saveQueue(confirmedRevision?: number): Promise<void> {
    this.queueDirty = true;
    if (this.queueConflict && confirmedRevision === undefined) { return Promise.resolve(); }
    const address = this.serverAddress;
    const epoch = this.queueEpoch;
    const generation = this.writeGeneration;
    const sequence = ++this.writeSequence;
    const payload: SonicoreQueuePayload = {
      track_ids: this.queue.map((track: SonicoreTrack): string => track.id), queue_idx: Math.max(0, this.queueIndex),
      shuffle_order: this.shuffleOrder.slice(), shuffle_idx: this.queueShuffleIndex, mode: this.queueMode
    };
    const pending = this.queueWrite.then(async (): Promise<void> => {
      try {
        this.requireQueueSession(address, epoch);
        if (generation !== this.writeGeneration) { return; }
        if (confirmedRevision !== undefined &&
          (confirmedRevision !== this.remoteQueue?.revision || confirmedRevision < this.targetRevision)) { return; }
        const result = await withSonicoreSession<SonicoreQueueWriteResult>(address, async (auth: SonicoreSession) => {
          this.requireQueueSession(address, epoch, auth);
          if (confirmedRevision === undefined && this.serverRevision < 0) {
            const baseline = await SonicoreClient.getQueue(address, auth.token);
            this.requireQueueSession(address, epoch, auth);
            if (baseline.revision !== 0 || baseline.tracks.length > 0) {
              return { revision: baseline.revision, conflict: true, remote: baseline };
            }
            this.serverRevision = 0;
          }
          return SonicoreClient.saveQueue(address, auth.token, payload, confirmedRevision ?? this.serverRevision);
        });
        this.requireQueueSession(address, epoch);
        if (result.conflict) {
          this.showQueueConflict(result.remote);
          this.scheduleQueueSync();
          return;
        }
        this.serverRevision = result.revision;
        if (this.writeSequence === sequence) {
          this.queueDirty = false;
          this.queueConflict = false;
          this.remoteQueue = undefined;
          this.queueRefreshError = '';
        }
      } catch (error) {
        if (epoch === this.queueEpoch && generation === this.writeGeneration) {
          this.showQueueConflict(this.remoteQueue);
          this.queueRefreshError = sonicoreString($r('app.string.err_queue_refresh'));
          this.scheduleQueueSync();
        }
        throw new Error(error instanceof Error ? error.message : sonicoreString($r('app.string.err_request')));
      }
    });
    this.queueWrite = pending.catch(() => {});
    return pending;
  }

  private async exitAccount(): Promise<void> {
    const context = this.getUIContext().getHostContext();
    if (!context || this.signingOut || this.conflictBusy) {
      return;
    }
    this.signingOut = true;
    this.updateRealtime();
    this.queueEpoch++;
    this.queueRead = undefined;
    this.queueRefreshError = '';
    this.signOutError = '';
    try {
      await this.queueWrite;
      await signOut(this.serverAddress);
      if (!this.homeDisposed) { this.onSignedOut(); }
    } catch (_) {
      this.signOutError = sonicoreString($r('app.string.err_sign_out'));
    } finally {
      this.signingOut = false;
      this.updateRealtime();
      if (this.signOutError && !this.homeDisposed && !this.queueReady) { this.readQueue().catch(() => {}); }
    }
  }

  @Builder
  private languageOption(label: Resource, language: string) {
    Button(label).layoutWeight(1).height(40).padding({ left: 4, right: 4 })
      .backgroundColor(this.languageDraft === language ? '#13654C' : '#F1F5F3')
      .fontColor(this.languageDraft === language ? '#FFFFFF' : '#14251F')
      .onClick(() => { this.languageDraft = language; this.languageStatus = 0; })
  }

  private applyLanguage(): void {
    try {
      i18n.System.setAppPreferredLanguage(this.languageDraft);
      if (this.languageDraft === 'default') {
        this.languageStatus = 1;
      } else {
        this.settingsSheetShown = false;
      }
    } catch (_) {
      this.languageStatus = 2;
    }
  }

  private async openAudioCache(): Promise<void> {
    this.audioCacheUsage = '';
    this.audioCachePercent = 0;
    const context = this.getUIContext().getHostContext();
    if (!context || this.audioCacheBusy) { return; }
    this.audioCacheBusy = true;
    this.audioCacheError = false;
    try {
      const usage = await SonicoreAudioCache.getUsageBytes(context);
      const limit = await SonicoreAudioCache.getLimit(context);
      const usedMb = usage === undefined ? 0 : usage / (1024 * 1024);
      this.audioCacheUsage = `${usage === undefined ? '—' : usedMb.toFixed(2)} MB / ${limit} MB`;
      this.audioCachePercent = limit > 0 ? Math.min(100, usedMb / limit * 100) : 0;
      this.audioCacheLimit = `${limit}`;
    } catch (_) {
      this.audioCacheError = true;
    } finally {
      this.audioCacheBusy = false;
    }
  }

  private async saveAudioCache(): Promise<void> {
    const context = this.getUIContext().getHostContext();
    if (!context || this.audioCacheBusy) { return; }
    const limit = Number(this.audioCacheLimit);
    this.audioCacheError = !/^\d+$/.test(this.audioCacheLimit) || !Number.isInteger(limit) || limit > 8192;
    if (this.audioCacheError) { return; }
    this.audioCacheBusy = true;
    try {
      await SonicoreAudioCache.setLimit(context, limit);
      this.settingsSheetShown = false;
    } catch (_) {
      this.audioCacheError = true;
    } finally {
      this.audioCacheBusy = false;
    }
  }

  @Builder
  private settingsSheet() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(this.settingsSection === 'language' ? $r('app.string.choose_app_language') :
          this.settingsSection === 'audioCache' ? $r('app.string.configure_audio_cache') : $r('app.string.about_app'))
          .fontSize(22).fontWeight(FontWeight.Bold).fontColor('#14251F').layoutWeight(1)
        Button() {
          Image($r('app.media.settings_close')).width(20).height(20).draggable(false)
        }.width(44).height(44).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText($r('app.string.close')).onClick(() => { this.settingsSheetShown = false; })
      }.width('100%')
      Scroll() {
        Column({ space: 8 }) {
          if (this.settingsSection === 'language') {
            Row({ space: 6 }) {
              this.languageOption($r('app.string.follow_system'), 'default')
              this.languageOption($r('app.string.language_zh'), 'zh-Hans')
              this.languageOption($r('app.string.language_en'), 'en')
            }.width('100%')
            if (this.languageStatus === 1) { Text($r('app.string.language_restart')).fontColor('#52665D') }
            else if (this.languageStatus === 2) { Text($r('app.string.err_language')).fontColor('#A42121') }
            else if (this.languageDraft === 'default') {
              Text($r('app.string.language_follow_confirm_hint')).fontColor('#52665D')
            } else {
              Text($r('app.string.language_confirm_hint', this.languageDraft === 'en' ? 'English' : '简体中文'))
                .fontColor('#52665D')
            }
          } else if (this.settingsSection === 'audioCache') {
            Text($r('app.string.audio_cache_usage', this.audioCacheUsage || '\u2014')).fontColor('#52665D')
            Stack({ alignContent: Alignment.Start }) {
              Row().width(`${this.audioCachePercent}%`).height(8).backgroundColor('#13654C')
            }.width('100%').height(8).borderRadius(4).clip(true).backgroundColor('#D1E8DD')
              .accessibilityText($r('app.string.audio_cache_usage', this.audioCacheUsage || '\u2014'))
            Text($r('app.string.audio_cache_hint')).fontColor('#52665D')
            if (this.audioCacheError) { Text($r('app.string.audio_cache_error')).fontColor('#A42121') }
            TextInput({ text: this.audioCacheLimit }).type(InputType.Number).maxLength(4)
              .accessibilityText($r('app.string.audio_cache')).enabled(!this.audioCacheBusy)
              .onChange((text: string) => { this.audioCacheLimit = text; this.audioCacheError = false; })
          } else {
            Text('Sonicore').fontSize(18).fontWeight(FontWeight.Medium).fontColor('#13654C')
            Text($r('app.string.about_description')).fontColor('#52665D')
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top)
      if (this.settingsSection !== 'about') {
        Row({ space: 8 }) {
          Button($r('app.string.cancel')).layoutWeight(1).backgroundColor('#F1F5F3').fontColor('#14251F')
            .onClick(() => { this.settingsSheetShown = false; })
           Button($r('app.string.settings_apply')).layoutWeight(1).backgroundColor('#13654C')
            .enabled(this.settingsSection === 'language' ? this.languageStatus !== 1 : !this.audioCacheBusy)
            .onClick(() => {
              if (this.settingsSection === 'language') { this.applyLanguage(); }
              else { this.saveAudioCache(); }
            })
        }.width('100%')
       }
    }.width('100%').height('100%').padding({ top: 8, bottom: 12, left: 20, right: 20 })
  }

  private async openSettings(): Promise<void> {
    const address = this.serverAddress;
    const session = sonicoreSessions.get(address);
    this.serverAdminAvailable = false;
    this.settingsDrawerShown = true;
    if (!session || !isSonicoreAdmin(session.role)) { return; }
    try {
      const profile = await withSonicoreSession<SonicoreProfile>(address,
        (auth: SonicoreSession): Promise<SonicoreProfile> => SonicoreClient.getProfile(address, auth.token));
      const current = sonicoreSessions.get(address);
      if (!this.homeDisposed && this.settingsDrawerShown && address === this.serverAddress &&
        current?.user_id === session.user_id && isSonicoreAdmin(current?.role)) {
        this.serverAdminAvailable = profile?.id === session.user_id && isSonicoreAdmin(profile.role);
      }
    } catch (_) {
      return;
    }
  }

  private closeSettings(nextSection: string = ''): void {
    if (this.drawerClosing) { return; }
    this.getUIContext().animateTo({ duration: 250, curve: Curve.EaseInOut, onFinish: () => {
      this.settingsDrawerShown = false;
      this.drawerClosing = false;
      if (this.homeDisposed || !nextSection) { return; }
      if (nextSection === 'servers') {
        this.onManageServers();
        return;
      }
      if (nextSection === 'serverAdmin') {
        if (!this.signingOut && isSonicoreAdmin(sonicoreSessions.get(this.serverAddress)?.role)) {
          this.onServerAdmin();
        }
        return;
      }
      this.settingsSection = nextSection;
      this.languageStatus = 0;
      if (nextSection === 'language') {
        try {
          const language = i18n.System.getAppPreferredLanguage();
          this.languageDraft = language.startsWith('zh') ? 'zh-Hans' : language.startsWith('en') ? 'en' : 'default';
        } catch (_) {
          this.languageDraft = 'default';
        }
      }
      this.settingsSheetShown = true;
      if (nextSection === 'audioCache') { this.openAudioCache(); }
    } }, () => {
      this.drawerClosing = true;
    });
  }

  @Builder
  private settingsMenuRow(label: Resource, icon: Resource, section: string, available: boolean = true) {
    Button() {
      Row({ space: 14 }) {
        Image(icon).width(22).height(22).draggable(false)
        Text(label).fontSize(16).fontColor('#14251F').layoutWeight(1)
        Text('\u203A').fontSize(24).fontColor('#52665D').backgroundColor(Color.Transparent)
      }.width('100%').padding({ left: 14, right: 14 })
    }.width('100%').constraintSize({ minHeight: 54 }).padding(0).borderRadius(14).backgroundColor('#F1F5F3')
      .accessibilityText(label).enabled(available).onClick(() => { this.closeSettings(section); })
  }

  @Builder
  private settingsDrawer() {
    Stack({ alignContent: Alignment.Start }) {
      Button().width('100%').height('100%').borderRadius(0).backgroundColor('#66000000')
        .accessibilityText($r('app.string.close')).onClick(() => { this.closeSettings(); })
        .transition(TransitionEffect.OPACITY.animation({ duration: 220, curve: Curve.EaseInOut }))
        .opacity(this.drawerClosing ? 0 : 1)
      Scroll() {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text($r('app.string.settings_menu_title')).fontSize(24).fontWeight(FontWeight.Bold)
              .fontColor('#14251F').layoutWeight(1)
            Button() {
               Image($r('app.media.mine_back')).width(20).height(20).draggable(false)
             }.width(32).height(44).padding(0).backgroundColor(Color.Transparent).accessibilityText($r('app.string.close'))
              .onClick(() => { this.closeSettings(); })
           }.width('100%').margin({ bottom: 12, right: -14 })
           this.settingsMenuRow($r('app.string.server_settings'), $r('app.media.settings_server'), 'servers',
             !this.signingOut)
           if (this.serverAdminAvailable) {
              this.settingsMenuRow($r('app.string.admin_management'), $r('app.media.server_gear'), 'serverAdmin', !this.signingOut)
           }
          this.settingsMenuRow($r('app.string.interface_language'), $r('app.media.settings_language'), 'language')
          this.settingsMenuRow($r('app.string.audio_cache'), $r('app.media.settings_cache'), 'audioCache',
            !this.audioCacheBusy)
          this.settingsMenuRow($r('app.string.about_app'), $r('app.media.settings_about'), 'about')
        }.width('100%').padding(20).alignItems(HorizontalAlign.Start)
      }.align(Alignment.Top)
        .width('78%').constraintSize({ maxWidth: 320 }).height('100%')
        .transition(TransitionEffect.move(TransitionEdge.START).animation({ duration: 250, curve: Curve.EaseInOut }))
        .translate({ x: this.drawerClosing ? -320 : 0 })
        .backgroundColor('#FFFFFF')
    }.width('100%').height('100%').enabled(!this.drawerClosing).clip(true)
  }

  @Builder
  private playbackIcon(icon: Resource, label: Resource, available: boolean, action: () => void,
    bottomAligned: boolean = false) {
    Button() {
      Image(icon).width(22).height(22).draggable(false)
    }.width(44).height(44).padding({ top: bottomAligned ? 22 : 0 }).backgroundColor(Color.Transparent)
      .accessibilityText(label).enabled(available).opacity(available ? 1 : 0.5).onClick(action)
  }

  private queueLabel(): Resource {
    return this.queue.length ? $r('app.string.queue_count', this.queue.length) : $r('app.string.empty_queue');
  }

  private openQueue(): void {
    this.queueLimit = 20;
    this.queueShown = true;
  }

  private openQueuePage(): void {
    this.queueShown = false;
    this.queuePage = true;
  }

  private closeQueuePage(returnToSheet: boolean): void {
    this.queuePage = false;
    this.queueShown = returnToSheet;
  }

  private removeQueueTracks(ids: string[]): void {
    if (!this.queueReady || this.signingOut || this.conflictBusy || !ids.length) { return; }
    const removed = new Set<string>(ids);
    const previous = this.queueIndex;
    const current = this.queue[previous]?.id;
    const keepDetached = previous < 0 && this.playback.started;
    const wasPlaying = this.playback.playing || (this.playOnRequest && this.playback.trackId !== current);
    const indices = new Map<number, number>();
    const remaining: SonicoreTrack[] = [];
    let preceding = 0;
    this.queue.forEach((track: SonicoreTrack, index: number): void => {
      if (!removed.has(track.id)) {
        indices.set(index, remaining.length);
        remaining.push(track);
        if (index < previous) { preceding++; }
      }
    });
    if (remaining.length === this.queue.length) { return; }
    const retained = indices.get(previous);
    this.queueReplacement++;
    this.queue = remaining;
    this.queueIndex = keepDetached && remaining.length ? -1 :
      retained ?? Math.max(0, Math.min(preceding, remaining.length - 1));
    this.shuffleOrder = this.shuffleOrder.filter((index: number): boolean => indices.has(index))
      .map<number>((index: number): number => indices.get(index) ?? 0);
    this.queueShuffleIndex = Math.max(0, this.shuffleOrder.indexOf(this.queueIndex));
    this.playRequest = remaining.length ? this.queueIndex : -1;
    this.preservePlayback = retained !== undefined || (keepDetached && remaining.length > 0);
    this.playOnRequest = wasPlaying && remaining.length > 0;
    this.playRevision++;
    this.saveQueue().catch(() => {});
  }

  private confirmClearQueue(): void {
    const epoch = this.queueEpoch;
    this.getUIContext().showAlertDialog({
      message: $r('app.string.confirm_clear_queue'),
      primaryButton: { value: $r('app.string.cancel'), action: () => {} },
      secondaryButton: { value: $r('app.string.clear_queue'), action: () => {
        if (epoch === this.queueEpoch && this.queueShown) {
          this.removeQueueTracks(this.queue.map<string>((track: SonicoreTrack): string => track.id));
        }
      } }
    });
  }

  @Builder
  private currentQueueTitle() {
    Row({ space: 6 }) {
      Text('当前播放').fontSize(20).fontWeight(FontWeight.Bold).fontColor('#14251F')
      Text(`共 ${this.queue.length} 首`).fontSize(12).fontColor('#52665D')
    }.layoutWeight(1).alignItems(VerticalAlign.Bottom)
  }

  @Builder
  private queueTracks(selection: boolean) {
    SonicoreTrackList({ serverAddress: this.serverAddress, tracks: this.queue.slice(0, this.queueLimit),
      queueLayout: true, queueSelection: selection, queueEditable: !this.signingOut,
      queueActiveId: this.playback.trackId, queueActuallyPlaying: this.playback.actuallyPlaying,
      onRowsRemoved: (ids: string[]) => { this.removeQueueTracks(ids); },
      onPlay: (id: string) => {
        const index = this.queue.findIndex((item: SonicoreTrack): boolean => item.id === id);
        if (index >= 0) { this.playbackControls?.playQueueIndex(index); }
      },
      onListEnd: () => {
        if (this.queueLimit < this.queue.length) { this.queueLimit += 20; }
      },
      registerSelectionBack: (handler: (() => boolean) | undefined) => {
        if (selection) { this.handleQueueSelectionBack = handler; }
      }
    }).layoutWeight(1)
  }

  @Builder
  private queuePanel() {
    Column({ space: 6 }) {
      Row({ space: 6 }) {
        this.currentQueueTitle()
        this.playbackIcon($r('app.media.menu_multiselect'), $r('app.string.track_multiselect'), true,
          () => { this.openQueuePage(); }, true)
        this.playbackIcon($r('app.media.selection_delete'), $r('app.string.clear_queue'), this.queue.length > 0 && !this.signingOut,
          () => { this.confirmClearQueue(); }, true)
      }.width('100%').padding({ left: 18, right: 18 }).alignItems(VerticalAlign.Bottom)
      if (this.queueRefreshError) {
        Text(this.queueRefreshError).fontColor('#A42121').padding({ left: 18, right: 18 })
      }
      this.queueTracks(false)
    }.width('100%').height('100%').padding({ top: 6, bottom: 18 })
  }

  @Builder
  private queueManagementPage() {
    Column({ space: 6 }) {
      Row({ space: 6 }) {
        this.playbackIcon($r('app.media.mine_back'), $r('app.string.back'), true, () => { this.closeQueuePage(true); }, true)
        this.currentQueueTitle()
        this.playbackIcon($r('app.media.selection_close'), $r('app.string.close'), true,
          () => { this.closeQueuePage(false); }, true)
      }.width('100%').padding({ left: 18, right: 18 }).alignItems(VerticalAlign.Bottom)
      if (this.queueRefreshError) {
        Text(this.queueRefreshError).fontColor('#A42121').padding({ left: 18, right: 18 })
      }
      this.queueTracks(true)
    }.width('100%').height('100%').padding({ top: 6, bottom: 18 }).backgroundColor('#FFFFFF')
  }

  @Builder
  private miniPlayer() {
    Stack({ alignContent: Alignment.Start }) {
      Stack({ alignContent: Alignment.Start }) {
        ForEach(this.playback.bufferedRanges, (range: SonicoreBufferedRange) => {
          Row().width(`${(range.end - range.start) * 100}%`).height('100%')
            .position({ x: `${range.start * 100}%`, y: 0 }).backgroundColor('#E4F2EA')
        }, (range: SonicoreBufferedRange): string => `${range.start}:${range.end}`)
        Row().width(`${this.playback.playedFraction * 100}%`).height('100%').backgroundColor('#C1E3D2')
        if (this.playback.loading) {
          Row().width('100%').height('100%').backgroundColor('#C1E3D2').opacity(this.miniPulse ? 0.65 : 0.15)
            .onAppear(() => {
              this.getUIContext().animateTo({ duration: 850, curve: Curve.EaseInOut, iterations: -1,
                playMode: PlayMode.Alternate }, () => { this.miniPulse = true; });
            })
            .onDisAppear(() => { this.miniPulse = false; })
        }
      }.width('100%').height('100%').borderRadius(23).clip(true).hitTestBehavior(HitTestMode.None)
      this.miniPlayerControls()
    }.width('calc(100% - 24vp)').height(46).backgroundColor('#FFFFFF')
      .borderRadius(23).border({ width: 1, color: '#DCE6E0' })
      .margin({ bottom: 8 })
      .shadow({ radius: 8, color: '#2014251F', offsetY: 2 })
  }

  @Builder
  private miniPlayerControls() {
    Row() {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 10 }) {
           SonicoreArtwork({ serverAddress: this.serverAddress, coverId: this.playback.coverId, thumbnailSize: 34 })
          Column({ space: 2 }) {
            Text(this.playback.title).fontSize(15).fontWeight(FontWeight.Medium).fontColor('#14251F')
              .width('100%').maxLines(1).textOverflow({ overflow: TextOverflow.MARQUEE })
            if (this.playback.artist || this.playback.album) {
              Text(this.playback.artist && this.playback.album ? `${this.playback.artist} · ${this.playback.album}` :
                this.playback.artist || this.playback.album)
                .fontSize(12).fontColor('#52665D').width('100%').maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%')
       }.layoutWeight(1).height(44).padding(0).backgroundColor(Color.Transparent)
        .accessibilityText(this.playback.title).onClick(() => { this.selectTab(1); })
       Button() {
         Image(this.playback.playing ? $r('app.media.player_pause') : $r('app.media.player_play'))
           .width(22).height(22).draggable(false)
       }.width(44).height(44).padding(0).backgroundColor(Color.Transparent)
         .accessibilityText(this.playback.playing ? $r('app.string.pause') : $r('app.string.play'))
         .enabled(this.playback.ready && !this.playback.loading)
         .onClick(() => { this.playbackControls?.togglePlayback(); })
      this.playbackIcon($r('app.media.player_queue'), this.queueLabel(), true, () => { this.openQueue(); })
     }.width('100%').height('100%').padding({ left: 8, right: 6 })
  }

  @Builder
  private menuItem(label: Resource, icon: Resource, index: number) {
    Button() {
      Column({ space: 3 }) {
        Image(icon).width(24).height(24).opacity(this.selectedTab === index ? 1 : 0.65)
        Text(label).fontSize(12).fontColor(this.selectedTab === index ? '#13654C' : '#52665D')
      }.width('100%')
    }
    .layoutWeight(1).height(58).backgroundColor(Color.Transparent)
    .accessibilityText(label).onClick(() => { this.selectTab(index); })
  }

  private showMiniPlayer(): boolean {
    return this.selectedTab !== 1 && this.playback.started && !!this.playback.trackId && !this.signingOut;
  }

  @Builder
  private queueConflictPreview($$: SonicoreQueueConflictPreview) {
    Column({ space: 4 }) {
      Text($$.label).fontWeight(FontWeight.Bold)
      if (!$$.tracks.length) {
        Text($r('app.string.queue_conflict_empty')).fontColor('#52665D')
      } else {
        Scroll() {
          Column({ space: 4 }) {
            ForEach($$.tracks, (track: SonicoreTrack) => {
              Text(track.title).width('100%').fontSize(14).padding({ top: 4, bottom: 4 })
            }, (track: SonicoreTrack): string => `${track.id}:${track.title}`)
          }.width('100%')
        }.width('100%').constraintSize({ maxHeight: 140 })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(10).backgroundColor('#F1F5F3').borderRadius(8)
  }

  @Builder
  private queueConflictPanel() {
    Stack({ alignContent: Alignment.Center }) {
      Column({ space: 10 }) {
        Text($r('app.string.queue_conflict_title')).fontSize(20).fontWeight(FontWeight.Bold)
        this.queueConflictPreview({ label: $r('app.string.queue_conflict_local'), tracks: this.queue })
        if (this.remoteQueue) {
          this.queueConflictPreview({ label: $r('app.string.queue_conflict_server'), tracks: this.remoteQueue.tracks })
          Text(`v${this.remoteQueue.revision}`).fontSize(12).fontColor('#52665D')
        }
        if ((!this.remoteQueue || this.remoteQueue.revision < this.targetRevision) && !this.queueRefreshError) {
          Text($r('app.string.queue_conflict_loading')).fontColor('#52665D')
        }
        if (this.queueRefreshError) {
          Text(this.queueRefreshError).fontColor('#A42121')
          Button($r('app.string.queue_conflict_retry')).enabled(!this.conflictBusy)
            .onClick(() => { this.reloadQueueConflict(); })
        }
        if (this.remoteQueue) {
          Row({ space: 8 }) {
            Button($r('app.string.queue_conflict_use_server')).layoutWeight(1)
              .enabled(!this.conflictBusy && (this.remoteQueue?.revision ?? -1) >= this.targetRevision)
              .onClick(() => { this.resolveQueueConflict(false); })
            Button($r('app.string.queue_conflict_keep_local')).layoutWeight(1)
              .enabled(!this.conflictBusy && (this.remoteQueue?.revision ?? -1) >= this.targetRevision)
              .onClick(() => { this.resolveQueueConflict(true); })
          }.width('100%')
        }
      }.width('92%').constraintSize({ maxWidth: 560 }).padding(16).borderRadius(16).backgroundColor('#FFFFFF')
    }.width('100%').height('100%').backgroundColor('#66000000')
  }

  build() {
         Stack({ alignContent: Alignment.Bottom }) {
      Column() {
         Stack({ alignContent: Alignment.Bottom }) {
         Stack({ alignContent: Alignment.TopStart }) {
          if (this.serverAddress.length > 0) {
             SonicoreLibrary({ serverAddress: this.serverAddress, scrollTail: 60,
             registerBackHandler: (handler: () => boolean) => { this.handleLibraryBack = handler; },
             onOpenSettings: () => { this.openSettings(); },
              onQueue: (tracks: SonicoreTrack[]): Promise<number> => this.appendTracks(tracks),
            onPlay: (tracks: SonicoreTrack[], trackId: string) => { this.play(tracks, trackId); } })
            .visibility(this.selectedTab === 0 ? Visibility.Visible : Visibility.None)
            SonicorePlayer({ serverAddress: this.serverAddress, queue: this.queue, playRequest: this.playRequest,
              playOnRequest: this.playOnRequest, queueMode: this.queueMode, shuffleOrder: this.shuffleOrder,
               preservePlayback: this.preservePlayback,
                onOpenQueue: () => { this.openQueue(); },
               onPlaybackChanged: (snapshot: SonicorePlaybackSnapshot, revision: number) => {
                 this.updatePlayback(snapshot, revision);
               },
               registerControls: (controls: SonicorePlaybackControls | undefined) => {
                 this.playbackControls = controls;
               },
              shuffleIndex: this.queueShuffleIndex,
              onQueueIndex: (index: number, id: string, revision: number): boolean =>
                this.selectQueueIndex(index, id, revision),
              onQueueMode: (mode: string, revision: number): boolean => this.changeQueueMode(mode, revision),
               onOpenSettings: () => { this.openSettings(); },
              playRevision: this.playRevision, showPlayerControls: this.selectedTab === 1 })
              SonicoreUser({ serverAddress: this.serverAddress, scrollTail: 60,
               onOpenSettings: () => { this.openSettings(); },
              signingOut: this.signingOut,
              registerBackHandler: (handler: () => boolean) => { this.handleUserBack = handler; },
              onQueue: (tracks: SonicoreTrack[]): Promise<number> => this.appendTracks(tracks),
            onPlay: (tracks: SonicoreTrack[], trackId: string) => { this.play(tracks, trackId); },
             onSignOut: () => { this.exitAccount(); } })
            .visibility(this.selectedTab === 2 ? Visibility.Visible : Visibility.None)
          } else {
            Column({ space: 12 }) {
              Text($r('app.string.no_server')).fontSize(16).fontColor('#52665D')
               Button($r('app.string.back_servers')).onClick(() => { this.onManageServers(); })
             }.width('100%').height('100%').padding(24)
           }
         }.width('100%').height('100%')
            if (this.showMiniPlayer()) {
             this.miniPlayer()
           }
         }.layoutWeight(1).width('100%')
        Text(this.signOutError).fontSize(14).fontColor('#A42121').padding(8)
          .visibility(this.signOutError ? Visibility.Visible : Visibility.None)
        Row() {
          this.menuItem($r('app.string.music'), $r('app.media.nav_songs'), 0)
          this.menuItem($r('app.string.player'), $r('app.media.nav_player'), 1)
          this.menuItem($r('app.string.mine'), $r('app.media.nav_user'), 2)
        }.width('100%').backgroundColor('#FFFFFF').border({ width: { top: 1 }, color: '#DCE6E0' })
          .bindSheet($$this.queueShown, this.queuePanel(), {
             preferType: SheetType.BOTTOM, width: '100%', height: '85%', showClose: false
          })
      }.width('100%').height('100%').backgroundColor('#E9F0EC')
        .enabled(!this.settingsDrawerShown && !this.queuePage && !this.queueConflict)
      if (this.settingsDrawerShown) { this.settingsDrawer() }
      if (this.queuePage) { this.queueManagementPage() }
      if (this.queueConflict) { this.queueConflictPanel() }
       }.width('100%').height('100%')
         .bindSheet($$this.settingsSheetShown, this.settingsSheet(), {
             preferType: SheetType.BOTTOM, width: '100%', height: this.settingsSection === 'about' ? '35%' : '48%',
             dragBar: false, showClose: false, backgroundColor: '#FFFFFF'
         })
    }
  private back(): boolean {
       if (this.settingsSheetShown) { this.settingsSheetShown = false; return true; }
      if (this.queueConflict) { return true; }
      if (this.queueShown) { this.queueShown = false; return true; }
       if (this.queuePage) {
         if (!this.handleQueueSelectionBack?.()) { this.closeQueuePage(true); }
         return true;
       }
       if (this.settingsDrawerShown) {
         this.closeSettings();
        return true;
      }
      if (this.signingOut || (this.selectedTab === 0 && this.handleLibraryBack()) ||
        (this.selectedTab === 2 && this.handleUserBack())) { return true; }
      const previous = this.tabHistory.pop();
      if (previous === undefined) { return false; }
      this.selectedTab = previous;
      return true;
  }
}
