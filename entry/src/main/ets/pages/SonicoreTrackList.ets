import { SonicoreClient, SonicoreSession, SonicoreTrack } from '../server/SonicoreClient';
import { sonicorePerformers } from '../SonicorePerformers';
import { sonicoreSessions, watchSonicoreSessions, withSonicoreSession } from '../server/SonicoreSessions';
import { canDownloadSonicore, saveSonicoreTrack } from '../server/SonicoreDownload';
import { SonicorePlaylistPicker } from './SonicorePlaylistPicker';
import { sonicoreString } from '../SonicoreStrings';

enum SonicoreFavoriteState {
  Loading,
  Failed,
  NotFavorite,
  Favorite
}

const SONICORE_MORE_WIDTH: number = 56;
const SWIPE_LABEL_SIZE: number = 13;

@Component
export struct SonicoreArtwork {
  @Prop @Watch('syncCoverToken') serverAddress: string = '';
  @Prop coverId: string = '';
  @Prop roundCover: boolean = false;
  @Prop largeCover: boolean = false;
  @Prop thumbnailSize: number = 44;
  @State private coverToken: string = '';
  private unwatchCoverSession?: () => void;

  aboutToAppear(): void {
    this.syncCoverToken();
    this.unwatchCoverSession = watchSonicoreSessions((address: string): void => {
      if (address === this.serverAddress) { this.syncCoverToken(); }
    });
  }

  aboutToDisappear(): void {
    this.unwatchCoverSession?.();
  }

  private syncCoverToken(): void {
    this.coverToken = sonicoreSessions.get(this.serverAddress)?.session_token ?? '';
  }

  private coverSource(): ResourceStr {
    const token = this.coverToken;
    if (!this.coverId || !token) { return $r('app.media.artwork_fallback'); }
    return `${this.serverAddress}/api/c/${encodeURIComponent(token)}/${encodeURIComponent(this.coverId)}?size=${this.largeCover ? 512 : 128}`;
  }

  build() {
    Image(this.coverSource()).alt($r('app.media.artwork_fallback')).objectFit(ImageFit.Cover)
      .width(this.largeCover ? '100%' : this.thumbnailSize).aspectRatio(1)
      .borderRadius(this.roundCover ? 22 : 6).clip(true).draggable(false)
  }
}

@Component
struct SonicorePlayingIndicator {
  @State private phase: number = 0;
  private timer: number = -1;

  aboutToDisappear(): void {
    this.stop();
  }

  private stop(): void {
    if (this.timer < 0) { return; }
    clearInterval(this.timer);
    this.timer = -1;
  }

  build() {
    Row({ space: 2 }) {
      Column().width(3).height(this.phase === 0 ? 13 : 5).borderRadius(1.5).backgroundColor('#13654C')
        .animation({ duration: 180, curve: Curve.EaseInOut })
      Column().width(3).height(this.phase === 1 ? 14 : 7).borderRadius(1.5).backgroundColor('#13654C')
        .animation({ duration: 180, curve: Curve.EaseInOut })
      Column().width(3).height(this.phase === 2 ? 12 : 4).borderRadius(1.5).backgroundColor('#13654C')
        .animation({ duration: 180, curve: Curve.EaseInOut })
    }.height(16).alignItems(VerticalAlign.Bottom)
      .onVisibleAreaChange([0], (isVisible: boolean, ratio: number) => {
        if (!isVisible || ratio <= 0) {
          this.stop();
        } else if (this.timer < 0) {
          this.timer = setInterval(() => { this.phase = (this.phase + 1) % 3; }, 200);
        }
      })
  }
}

@Component
export struct SonicoreTrackList {
  @Consume sonicorePlayingTrackId: string;
  @Consume sonicoreTrackAnimating: boolean;
  @BuilderParam listHeader: () => void = this.emptyHeader;
  @BuilderParam listFooter: () => void = this.emptyHeader;
  scrollController: Scroller = new Scroller();
  onListEnd: () => void = () => {};
  consumeListScroll: (offset: number, position: number) => number = (offset: number) => offset;
  consumeDragScroll?: (offset: number, position: number) => number;
  @Prop allowHeaderOverscroll: boolean = false;
  @Prop refreshScroll: boolean = false;
  @Prop fillListViewport: boolean = false;
  @Prop scrollTail: number = 0;
  @Prop @Watch('onTracksChanged') tracks: SonicoreTrack[] = [];
  @Prop serverAddress: string = '';
  @Prop trackContext: string = '';
  @Prop enableTrackMenu: boolean = false;
  @Prop gridLayout: boolean = false;
  @Prop removalContext: string = '';
  @Prop removalPlaylistId: string = '';
  @Prop queueLayout: boolean = false;
  @Prop queueSelection: boolean = false;
  @Prop queueActiveId: string = '';
  @Prop queueActuallyPlaying: boolean = false;
  @Prop queueEditable: boolean = true;
  onRowsRemoved: (ids: string[]) => void = () => {};
  onPlay: (trackId: string) => void = () => {};
  onQueue: (tracks: SonicoreTrack[]) => Promise<number> = async () => 0;
  registerSelectionBack: (handler: (() => boolean) | undefined) => void = () => {};
  @State private selecting: boolean = false;
  @State private selectedIds: string[] = [];
  @State private menuIndex: number = -1;
  @State private favoriteStates: Map<string, SonicoreFavoriteState> = new Map<string, SonicoreFavoriteState>();
  @State private pickerShown: boolean = false;
  @State private actionBusy: boolean = false;
  @State private pickerTrackIds: string[] = [];
  @State private swipeIndex: number = -1;
  @State private swipeShift: number = 0;
  @State private removalWidth: number = 88;
  @State private swipeCardHeight: number = 60;
  private trackCardHeights: Map<number, number> = new Map<number, number>();
  private swipeTracking: boolean = false;

  aboutToAppear(): void {
    this.selecting = this.queueSelection;
    this.prefetchFavorites();
    this.registerSelectionBack((): boolean => {
      if (this.pickerShown) {
        this.pickerShown = false;
      } else if (this.menuIndex >= 0) {
        this.menuIndex = -1;
      } else if (this.selecting && !this.queueSelection) {
        this.exitSelection();
      } else if (this.swipeTracking) {
        this.settleSwipe();
      } else {
        return false;
      }
      return true;
    });
  }

  aboutToDisappear(): void {
    this.registerSelectionBack(undefined);
  }

  private onTracksChanged(): void {
    this.menuIndex = -1;
    this.swipeIndex = -1;
    this.swipeShift = 0;
    this.swipeTracking = false;
    this.prefetchFavorites();
    if (!this.selecting) { return; }
    const loadedIds = new Set<string>(this.tracks.map<string>((track: SonicoreTrack): string => this.selectionId(track)));
    this.selectedIds = this.selectedIds.filter((id: string): boolean => loadedIds.has(id));
    if (!this.tracks.length && !this.queueSelection) { this.exitSelection(); }
  }

  private exitSelection(): void {
    this.selecting = false;
    this.selectedIds = [];
  }

  private toggleSelection(id: string): void {
    this.selectedIds = this.selectedIds.includes(id) ?
      this.selectedIds.filter((selectedId: string): boolean => selectedId !== id) : this.selectedIds.concat([id]);
  }

  private selectionId(track: SonicoreTrack): string {
    return this.removalContext === 'history' && track.historyId ? track.historyId : track.id;
  }

  private selectedTracks(): SonicoreTrack[] {
    const selected = new Set<string>(this.selectedIds);
    return this.tracks.filter((track: SonicoreTrack): boolean => selected.has(this.selectionId(track)));
  }

  private selectedTrackIds(): string[] {
    return Array.from<string>(new Set<string>(this.selectedTracks().map<string>((track: SonicoreTrack): string => track.id)));
  }

  private addSelectionToQueue(): void {
    const remaining = new Set<string>(this.selectedTrackIds());
    this.addToQueue(this.selectedTracks().filter((track: SonicoreTrack): boolean => remaining.delete(track.id)));
  }

  private async addToQueue(tracks: SonicoreTrack[]): Promise<void> {
    if (this.actionBusy || !tracks.length) { return; }
    this.actionBusy = true;
    try {
      const added = await this.onQueue(tracks);
      this.notify(added > 0 ? $r('app.string.added_queue') : $r('app.string.already_queued'));
    } catch (_) {
      this.notify($r('app.string.err_queue_sync'));
    } finally {
      this.actionBusy = false;
    }
  }

  private notify(message: Resource): void {
    this.getUIContext().getPromptAction().showToast({ message });
  }

  private pickPlaylist(ids: string[]): void {
    if (this.actionBusy || this.pickerShown || !ids.length) { return; }
    this.pickerTrackIds = ids.slice();
    this.pickerShown = true;
  }

  private prefetchFavorites(): void {
    if (!this.enableTrackMenu && !this.queueSelection) { return; }
    const ids: string[] = [];
    for (const track of this.tracks) {
      if (!this.favoriteStates.has(track.id)) {
        this.favoriteStates.set(track.id, SonicoreFavoriteState.Loading);
        ids.push(track.id);
      }
    }
    if (ids.length) { this.loadFavorites(ids); }
  }

  private async loadFavorites(ids: string[]): Promise<void> {
    try {
      const statuses = await withSonicoreSession<Map<string, boolean>>(this.serverAddress, (auth: SonicoreSession) =>
        SonicoreClient.checkFavorites(this.serverAddress, auth.token, ids));
      for (const id of ids) {
        this.favoriteStates.set(id, statuses.get(id) ? SonicoreFavoriteState.Favorite : SonicoreFavoriteState.NotFavorite);
      }
    } catch (_) {
      for (const id of ids) { this.favoriteStates.set(id, SonicoreFavoriteState.Failed); }
    }
    this.favoriteStates = new Map<string, SonicoreFavoriteState>(this.favoriteStates);
  }

  private favoriteLabel(id: string): Resource {
    switch (this.favoriteStates.get(id)) {
      case SonicoreFavoriteState.Favorite: return $r('app.string.unfavorite');
      case SonicoreFavoriteState.NotFavorite: return $r('app.string.favorite');
      case SonicoreFavoriteState.Failed: return $r('app.string.err_favorite_read');
      default: return $r('app.string.favorite_loading');
    }
  }

  private canToggleFavorite(id: string): boolean {
    const state = this.favoriteStates.get(id);
    return state === SonicoreFavoriteState.Favorite || state === SonicoreFavoriteState.NotFavorite;
  }

  private selectionFavoritesKnown(): boolean {
    return this.selectedIds.length > 0 && this.selectedTrackIds().every((id: string): boolean => this.canToggleFavorite(id));
  }

  private selectionAllFavorited(): boolean {
    return this.selectedTrackIds().every((id: string): boolean => this.favoriteStates.get(id) === SonicoreFavoriteState.Favorite);
  }

  private toggleSelectionFavorite(): void {
    if (!this.selectionFavoritesKnown()) { return; }
    this.updateFavorites(this.selectedTrackIds(), !this.selectionAllFavorited());
  }

  private async updateFavorites(ids: string[], favorite: boolean, fromSwipe: boolean = false): Promise<void> {
    if (this.actionBusy || !ids.length) { return; }
    this.actionBusy = true;
    try {
      await withSonicoreSession<void>(this.serverAddress, (auth: SonicoreSession) =>
        SonicoreClient.setFavorites(this.serverAddress, auth.token, ids, favorite));
      const state = favorite ? SonicoreFavoriteState.Favorite : SonicoreFavoriteState.NotFavorite;
      for (const id of ids) { this.favoriteStates.set(id, state); }
      this.favoriteStates = new Map<string, SonicoreFavoriteState>(this.favoriteStates);
      if (!favorite && this.removalContext === 'favorites') { this.onRowsRemoved(ids); }
      this.notify(favorite ? $r('app.string.favorited') : $r('app.string.unfavorited'));
    } catch (_) {
      if (fromSwipe) { this.settleSwipe(); }
      this.notify($r('app.string.err_favorite'));
    } finally {
      this.actionBusy = false;
    }
  }

  private canSwipe(): boolean {
    return this.enableTrackMenu && !this.gridLayout && !this.selecting && !this.actionBusy && this.menuIndex < 0;
  }

  private canRemove(track: SonicoreTrack): boolean {
    return this.removalContext === 'favorites' || (this.removalContext === 'history' && !!track.historyId);
  }

  private settleSwipe(): void {
    this.swipeTracking = false;
    this.getUIContext().animateTo({ duration: 200, curve: Curve.EaseOut }, () => {
      this.swipeShift = 0;
    });
  }

  private moveSwipe(track: SonicoreTrack, index: number, delta: number): void {
    if (!this.swipeTracking || !this.canSwipe() || this.swipeIndex !== index) { return; }
    const shift = delta;
    this.swipeShift = shift <= 0 ? Math.max(-SONICORE_MORE_WIDTH, shift) :
      this.canRemove(track) ? Math.min(this.removalWidth, shift) : 48 * shift / (96 + shift);
  }

  private finishSwipe(track: SonicoreTrack, index: number, delta: number): void {
    if (!this.swipeTracking || this.swipeIndex !== index) { return; }
    if (!this.canSwipe()) { this.settleSwipe(); return; }
    const shift = delta;
    const remove = this.canRemove(track) && shift >= this.removalWidth;
    if (remove) {
      this.swipeTracking = false;
      this.swipeShift = this.removalWidth;
      if (this.removalContext === 'favorites') { this.updateFavorites([track.id], false, true); }
       else { this.removeTracks([track]); }
    } else if (shift <= -SONICORE_MORE_WIDTH) {
      this.openTrackMenu(index);
    } else {
      this.settleSwipe();
    }
  }

  private deleteId(track: SonicoreTrack): string {
    if (this.removalContext === 'history') { return track.historyId ?? ''; }
    return this.queueSelection || (this.removalContext === 'playlist-detail' && !!this.removalPlaylistId) ? track.id : '';
  }

  private deleteLabel(): Resource {
    if (this.queueSelection) { return $r('app.string.confirm_remove'); }
    return this.removalContext === 'history' ? $r('app.string.remove_history') : $r('app.string.remove_playlist_tracks');
  }

  private requestRemoveTracks(tracks: SonicoreTrack[]): void {
    if (this.actionBusy || !tracks.length) { return; }
    if (this.queueSelection) {
      this.onRowsRemoved(tracks.map<string>((track: SonicoreTrack): string => track.id));
      return;
    }
    if (this.removalContext !== 'playlist-detail') {
      this.removeTracks(tracks);
      return;
    }
    this.getUIContext().showAlertDialog({
       message: $r('app.string.remove_playlist_tracks'),
      primaryButton: { value: $r('app.string.cancel'), action: () => {} },
      secondaryButton: { value: $r('app.string.confirm_remove'), action: () => { this.removeTracks(tracks); } }
    });
  }

  private async removeTracks(tracks: SonicoreTrack[]): Promise<void> {
    const ids = Array.from<string>(new Set<string>(tracks.map<string>((track: SonicoreTrack): string => this.deleteId(track))
      .filter((id: string): boolean => !!id)));
    if (this.actionBusy || !ids.length) { return; }
    const history = this.removalContext === 'history';
    const playlistId = this.removalPlaylistId;
    this.actionBusy = true;
    try {
      await withSonicoreSession<void>(this.serverAddress, (auth: SonicoreSession) =>
        history ? SonicoreClient.removeHistory(this.serverAddress, auth.token, ids) :
          SonicoreClient.removePlaylistTracks(this.serverAddress, auth.token, playlistId, ids));
      this.onRowsRemoved(ids);
    } catch (_) {
      this.settleSwipe();
      this.notify(history ? $r('app.string.err_remove_history') : $r('app.string.err_remove_playlist_tracks'));
    } finally {
      this.actionBusy = false;
    }
  }

  private openTrackMenu(index: number): void {
    if (!this.enableTrackMenu || this.selecting || this.actionBusy) { return; }
    this.settleSwipe();
    this.menuIndex = index;
  }

  private async download(id: string): Promise<void> {
    const context = this.getUIContext().getHostContext();
    const auth = sonicoreSessions.get(this.serverAddress);
    if (this.actionBusy || !context || !auth || !canDownloadSonicore(auth.role)) { return; }
    this.actionBusy = true;
    try {
      if (await saveSonicoreTrack(context, this.serverAddress, auth, id)) { this.notify($r('app.string.download_complete')); }
    } catch (_) {
      this.notify($r('app.string.err_download'));
    } finally {
      this.actionBusy = false;
    }
  }

  @Builder
  private playlistPicker() {
    SonicorePlaylistPicker({ serverAddress: this.serverAddress, trackIds: this.pickerTrackIds,
      onDone: () => { this.pickerShown = false; } })
  }

  @Builder
  private trackMenu(track: SonicoreTrack) {
    Menu() {
      MenuItem({ content: $r('app.string.track_multiselect'), startIcon: $r('app.media.menu_multiselect') }).onClick(() => {
        this.menuIndex = -1;
        this.selectedIds = [this.selectionId(track)];
        this.selecting = true;
      })
      MenuItem({ content: $r('app.string.add_queue'), startIcon: $r('app.media.menu_queue') }).onClick(() => {
        this.menuIndex = -1;
        this.addToQueue([track]);
      })
      MenuItem({ content: $r('app.string.add_playlist'), startIcon: $r('app.media.menu_playlist') }).onClick(() => {
        this.menuIndex = -1;
        this.pickPlaylist([track.id]);
      })
      MenuItem({ content: this.favoriteLabel(track.id),
        startIcon: this.favoriteStates.get(track.id) === SonicoreFavoriteState.Favorite ?
          $r('app.media.menu_favorite_filled') : $r('app.media.menu_favorite') })
        .enabled(!this.actionBusy && this.canToggleFavorite(track.id))
        .onClick(() => {
          if (!this.canToggleFavorite(track.id)) { return; }
          this.menuIndex = -1;
          this.updateFavorites([track.id], this.favoriteStates.get(track.id) === SonicoreFavoriteState.NotFavorite);
        })
      if (canDownloadSonicore(sonicoreSessions.get(this.serverAddress)?.role)) {
        MenuItem({ content: $r('app.string.download_original'), startIcon: $r('app.media.menu_download') }).onClick(() => {
          this.menuIndex = -1;
          this.download(track.id);
        })
      }
      if (this.deleteId(track)) {
        MenuItem({ content: this.deleteLabel(), startIcon: $r('app.media.menu_delete') })
          .enabled(!this.actionBusy).onClick(() => {
            this.menuIndex = -1;
            this.requestRemoveTracks([track]);
          })
      }
    }
  }

  @Builder
  private emptyHeader() {}

  @Builder
  private selectionButton(icon: Resource, label: Resource, available: boolean, action: () => void) {
    Button() {
      Image(icon).width(22).height(22).draggable(false)
    }.width(44).height(44).padding(0).backgroundColor(Color.Transparent)
      .accessibilityText(label).enabled(available).opacity(available ? 1 : 0.4).onClick(action)
  }

  @Builder
  private selectLoadedButton() {
    Button() {
      Image($r('app.media.menu_multiselect')).width(22).height(22).draggable(false)
    }.width(44).height(44).padding(0).backgroundColor(this.allLoadedSelected() ? '#CCE7D9' : Color.Transparent)
      .accessibilityText($r('app.string.track_select_loaded'))
      .accessibilitySelected(this.allLoadedSelected())
      .enabled(!this.actionBusy && this.tracks.length > 0)
      .onClick(() => {
        this.selectedIds = this.allLoadedSelected() ? [] : Array.from<string>(new Set<string>(
           this.tracks.map<string>((track: SonicoreTrack): string => this.selectionId(track))));
      })
  }

  private allLoadedSelected(): boolean {
    const selected = new Set<string>(this.selectedIds);
    return this.tracks.length > 0 && this.tracks.every((track: SonicoreTrack): boolean => selected.has(this.selectionId(track)));
  }

  @Builder
  private selectionControls() {
    Row() {
      if (this.selecting) {
         Text($r('app.string.track_selected_count', this.selectedIds.length))
           .fontColor('#13654C').fontWeight(FontWeight.Medium).layoutWeight(1)
           .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        this.selectLoadedButton()
        if (this.selectedIds.length > 0) {
          if (!this.queueSelection) {
            this.selectionButton($r('app.media.menu_queue'), $r('app.string.add_queue'),
              !this.actionBusy, () => { this.addSelectionToQueue(); })
          }
          this.selectionButton($r('app.media.menu_playlist'), $r('app.string.add_playlist'),
             !this.actionBusy, () => { this.pickPlaylist(this.selectedTrackIds()); })
            if (!this.queueSelection && (this.removalContext === 'history' || this.removalContext === 'playlist-detail')) {
             this.selectionButton($r('app.media.menu_delete'), this.deleteLabel(),
                !this.actionBusy &&
                  this.selectedTracks().some((track: SonicoreTrack): boolean => !!this.deleteId(track)),
               () => { this.requestRemoveTracks(this.selectedTracks()); })
           }
        }
         if (this.selectedIds.length > 0 && !this.selectedTrackIds().some((id: string): boolean =>
          this.favoriteStates.get(id) === SonicoreFavoriteState.Failed)) {
          Button() {
            Image(this.selectionAllFavorited() ? $r('app.media.menu_favorite_filled') : $r('app.media.menu_favorite'))
              .width(22).height(22).draggable(false)
          }.width(44).height(44).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText(this.selectionAllFavorited() ? $r('app.string.unfavorite') : $r('app.string.favorite'))
            .enabled(!this.actionBusy && this.selectionFavoritesKnown())
            .opacity(!this.actionBusy && this.selectionFavoritesKnown() ? 1 : 0.4)
             .onClick(() => { this.toggleSelectionFavorite(); })
        }
        if (this.queueSelection && this.selectedIds.length > 0) {
          this.selectionButton($r('app.media.selection_delete'), this.deleteLabel(),
            !this.actionBusy && this.queueEditable, () => { this.requestRemoveTracks(this.selectedTracks()); })
        }
      }
      if (!this.queueSelection) {
        this.selectionButton($r('app.media.selection_close'), $r('app.string.cancel'), true,
          () => { this.exitSelection(); })
      }
    }.width('100%').padding({ left: 10, right: 10 }).backgroundColor('#FFFFFF').justifyContent(FlexAlign.End)
  }

  private subtitle(track: SonicoreTrack): string {
    const artistLine = sonicorePerformers(track);
    const albumLine = track.albums?.[0]?.title?.trim() || track.album?.trim() || '';
    if (this.trackContext === 'albums') { return artistLine; }
    if (this.trackContext === 'artists') { return albumLine; }
    return artistLine && albumLine ? `${artistLine} · ${albumLine}` : artistLine || albumLine;
  }

  @Builder
  private trackCard(track: SonicoreTrack, index: number) {
    Stack() {
      if (this.swipeIndex === index && this.swipeShift > 0 && this.canRemove(track)) {
        Text(this.removalContext === 'favorites' ? $r('app.string.unfavorite') : $r('app.string.remove_history'))
          .width(this.removalWidth).height(this.swipeCardHeight).position({ x: 0, y: 0 })
          .fontSize(SWIPE_LABEL_SIZE).fontColor(Color.White).textAlign(TextAlign.Center)
          .backgroundColor('#A42121').hitTestBehavior(HitTestMode.None)
      }
       if (this.swipeIndex === index && this.swipeShift < 0 && !this.selecting) {
         Row() {
           Text('\u22EE').width(SONICORE_MORE_WIDTH).height(44).fontSize(24)
             .textAlign(TextAlign.Center).fontColor('#13654C')
         }.width('100%').justifyContent(FlexAlign.End).hitTestBehavior(HitTestMode.None)
      }
        Button({ type: ButtonType.Normal }) {
          if (this.gridLayout) {
                 Column({ space: 4 }) {
              SonicoreArtwork({ serverAddress: this.serverAddress, coverId: track.cover_image_id ?? '', largeCover: true })
               Row({ space: 6 }) {
                 if (this.sonicoreTrackAnimating && this.sonicorePlayingTrackId === track.id) {
                   SonicorePlayingIndicator()
                 }
                 Text(track.title).fontSize(16).fontColor('#14251F').maxLines(1)
                   .layoutWeight(1).textOverflow({ overflow: TextOverflow.Ellipsis })
               }.width('100%')
              Text(this.subtitle(track)).fontSize(13).fontColor('#52665D').maxLines(1).height(20)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }.width('100%').alignItems(HorizontalAlign.Start)
          } else {
            Row({ space: 12 }) {
              SonicoreArtwork({ serverAddress: this.serverAddress, coverId: track.cover_image_id ?? '' })
            Column({ space: 4 }) {
              Text(track.title).fontSize(16).fontColor('#14251F').maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.subtitle(track)) {
                Text(this.subtitle(track)).fontSize(13).fontColor('#52665D').maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              if (this.sonicoreTrackAnimating && this.sonicorePlayingTrackId === track.id) {
                 SonicorePlayingIndicator()
              }
              if (!this.selecting) {
                Image($r('app.media.player_play')).width(24).height(24).draggable(false)
             }
          }.width('100%')
          }
        }.width('100%').padding({ left: 10, right: 12, top: 8, bottom: 8 })
          .borderRadius(8).backgroundColor(this.selectedIds.includes(this.selectionId(track)) ? '#CCE7D9' : '#FFFFFF')
           .accessibilityText(this.selecting ? track.title : sonicoreString($r('app.string.play_track'), track.title))
           .accessibilitySelected(this.selectedIds.includes(this.selectionId(track)))
            .translate({ x: this.swipeIndex === index ? this.swipeShift : 0 })
            .onSizeChange((_previous: SizeOptions, current: SizeOptions) => {
              const cardHeight = Number(current.height);
              if (cardHeight > 0) {
                this.trackCardHeights.set(index, cardHeight);
                if (this.swipeIndex === index) { this.swipeCardHeight = cardHeight; }
              }
            })
           .onClick(() => {
             if (this.swipeIndex === index && this.swipeShift !== 0) { return; }
             if (this.selecting) { this.toggleSelection(this.selectionId(track)); } else { this.onPlay(track.id); }
           })
           .priorityGesture(GestureGroup(GestureMode.Exclusive,
             PanGesture({ fingers: 1, direction: this.enableTrackMenu && !this.gridLayout && !this.selecting ?
               PanDirection.Horizontal : PanDirection.None })
               .onActionStart((event: GestureEvent) => {
                 if (!this.canSwipe()) { return; }
                  this.swipeIndex = index;
                  if (this.canRemove(track)) {
                    const ui = this.getUIContext();
                    this.removalWidth = Math.ceil(ui.px2vp(ui.getMeasureUtils().measureText({
                      textContent: sonicoreString(this.removalContext === 'favorites' ?
                        $r('app.string.unfavorite') : $r('app.string.remove_history')), fontSize: SWIPE_LABEL_SIZE
                    }))) + 4;
                  }
                  this.swipeCardHeight = this.trackCardHeights.get(index) ?? 60;
                 this.swipeTracking = true;
                 this.moveSwipe(track, index, event.offsetX);
               })
               .onActionUpdate((event: GestureEvent) => { this.moveSwipe(track, index, event.offsetX); })
               .onActionEnd((event: GestureEvent) => { this.finishSwipe(track, index, event.offsetX); })
               .onActionCancel(() => {
                 if (this.swipeTracking && this.swipeIndex === index) { this.settleSwipe(); }
               }),
             LongPressGesture({ duration: 300, repeat: false }).onAction(() => { this.openTrackMenu(index); })
           ))
           .bindMenu(this.enableTrackMenu && !this.selecting && this.menuIndex === index, this.trackMenu(track), {
            onDisappear: () => { if (this.menuIndex === index) { this.menuIndex = -1; } }
           })
    }.width('100%').borderRadius(8).clip(true)
  }

  @Builder
  private queueRows() {
    List({ space: this.queueSelection ? 8 : 0 }) {
      ForEach(this.tracks, (track: SonicoreTrack) => {
        ListItem() {
          Row() {
            Button({ type: ButtonType.Normal }) {
              Row({ space: this.queueSelection ? 12 : 10 }) {
                if (this.queueSelection) {
                  SonicoreArtwork({ serverAddress: this.serverAddress, coverId: track.cover_image_id ?? '' })
                 } else if (this.queueActuallyPlaying && this.queueActiveId === track.id) {
                   SonicorePlayingIndicator()
                 }
                 if (this.queueSelection) {
                 Column({ space: 4 }) {
                  Text(track.title).fontSize(16).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                     .fontColor(this.queueActiveId === track.id ? '#13654C' : '#14251F')
                    if (this.queueSubtitle(track)) {
                      Text(this.queueSubtitle(track))
                        .fontSize(13).fontColor('#52665D').maxLines(1)
                       .textOverflow({ overflow: TextOverflow.Ellipsis })
                   }
                 }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                 } else {
                   Text() {
                     Span(track.title).fontSize(16).fontColor('#14251F')
                     Span(this.queueArtist(track) ? ` · ${this.queueArtist(track)}` : '').fontSize(13).fontColor('#52665D')
                   }.layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                 }
                if (this.queueSelection && this.queueActuallyPlaying && this.queueActiveId === track.id) {
                  SonicorePlayingIndicator()
                }
              }.width('100%')
            }.layoutWeight(1).padding(this.queueSelection ? { left: 10, right: 12, top: 8, bottom: 8 } :
              { left: 8, right: 8, top: 0, bottom: 0 }).borderRadius(8)
              .constraintSize(this.queueSelection ? {} : { minHeight: 58, maxHeight: 58 })
              .backgroundColor(this.queueSelection ?
                (this.selectedIds.includes(track.id) ? '#CCE7D9' : '#FFFFFF') : Color.Transparent)
              .accessibilitySelected(this.queueSelection && this.selectedIds.includes(track.id))
              .onClick(() => {
                if (this.queueSelection) { this.toggleSelection(track.id); }
                else { this.onPlay(track.id); }
              })
            if (!this.queueSelection) {
              this.selectionButton($r('app.media.selection_close'), $r('app.string.confirm_remove'),
                this.queueEditable, () => { this.onRowsRemoved([track.id]); })
            }
          }.width('100%').padding({ left: 18, right: 18 })
            .backgroundColor(!this.queueSelection && this.queueActuallyPlaying && this.queueActiveId === track.id ?
              '#D1E8DD' : Color.Transparent)
        }
      }, (track: SonicoreTrack): string => track.id)
    }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
      .divider(this.queueSelection ? null : { strokeWidth: 1, color: '#E4EBE7', startMargin: 18, endMargin: 18 })
      .onReachEnd(() => { this.onListEnd(); })
  }

  private queueSubtitle(track: SonicoreTrack): string {
    const artist = this.queueArtist(track);
    const album = track.albums?.[0]?.title?.trim() || track.album?.trim() || '';
    return artist && album ? `${artist} · ${album}` : artist || album;
  }

  private queueArtist(track: SonicoreTrack): string {
    return sonicorePerformers(track);
  }

  @Builder
  private trackRows() {
      if (this.gridLayout) {
        GridRow({ columns: 2, gutter: 8 }) {
          ForEach(this.tracks, (track: SonicoreTrack, index: number) => {
            GridCol() { this.trackCard(track, index) }
         }, (track: SonicoreTrack, index: number): string => track.historyId ?? `${track.id}:${index}`)
        }.width('100%')
      } else {
        ForEach(this.tracks, (track: SonicoreTrack, index: number) => {
          this.trackCard(track, index)
        }, (track: SonicoreTrack, index: number): string => `${track.id}:${index}`)
      }
  }

  build() {
    Column({ space: 4 }) {
      if (this.queueLayout) {
        if (this.queueSelection) { this.selectionControls() }
        if (this.tracks.length) { this.queueRows() }
        else { Text($r('app.string.empty_queue')).fontColor('#52665D').padding({ left: 18, right: 18 }) }
      } else if (this.enableTrackMenu) {
        this.listHeader()
        if (this.selecting) { this.selectionControls() }
        Scroll(this.scrollController) {
          Column({ space: 8 }) {
            this.trackRows()
            this.listFooter()
           }.width('100%').padding({ left: 18, right: 18, bottom: this.scrollTail }).alignItems(HorizontalAlign.Start)
            .onSizeChange(() => {
              if (this.fillListViewport && this.scrollController.isAtEnd()) { this.onListEnd(); }
            })
        }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
          .edgeEffect(this.allowHeaderOverscroll && !this.refreshScroll ? EdgeEffect.Spring : EdgeEffect.None,
            { alwaysEnabled: this.allowHeaderOverscroll || this.refreshScroll })
          .nestedScroll({ scrollForward: this.refreshScroll ? NestedScrollMode.PARENT_FIRST : NestedScrollMode.SELF_ONLY,
            scrollBackward: this.refreshScroll ? NestedScrollMode.SELF_FIRST : NestedScrollMode.SELF_ONLY })
          .onReachEnd(() => { this.onListEnd(); })
          .onWillScroll((x: number, y: number, _state: ScrollState, source: ScrollSource): OffsetResult => {
            if (source === ScrollSource.DRAG && this.consumeDragScroll) {
              return { xOffset: x, yOffset: this.consumeDragScroll(y, this.scrollController.currentOffset().yOffset) };
            }
            return { xOffset: x, yOffset: source === ScrollSource.DRAG || source === ScrollSource.FLING ?
              this.consumeListScroll(y, this.scrollController.currentOffset().yOffset) : y };
          })
      } else {
        this.trackRows()
      }
    }.width('100%').bindSheet($$this.pickerShown, this.playlistPicker(), { height: SheetSize.MEDIUM, showClose: true })
  }
}
