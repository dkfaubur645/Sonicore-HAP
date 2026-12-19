import { SonicoreAlbumInfo, SonicoreArtistInfo, SonicoreClient, SonicoreCollection, SonicoreCollectionDetail,
  SonicoreSession, SonicoreTrack } from '../server/SonicoreClient';
import { withSonicoreSession } from '../server/SonicoreSessions';
import { SonicoreArtwork, SonicoreTrackList } from './SonicoreTrackList';
import { sonicoreString } from '../SonicoreStrings';
import { SonicoreListSpinner } from './SonicoreListSpinner';

const DETAIL_PAGE_SIZE: number = 20;

export interface SonicoreMusicDetailParams {
  collection: SonicoreCollection;
  collectionType: string;
}

@Component
export struct SonicoreMusicDetail {
  params?: SonicoreMusicDetailParams = undefined;
  @Prop serverAddress: string = '';
  @Prop scrollTail: number = 0;
  @Link gridLayout: boolean;
  onPlay: (tracks: SonicoreTrack[], trackId: string) => void = () => {};
  onQueue: (tracks: SonicoreTrack[]) => Promise<number> = async () => 0;
  registerSelectionBack: (handler: (() => boolean) | undefined) => void = () => {};
  @State private tracks: SonicoreTrack[] = [];
  @State private albumInfo: SonicoreAlbumInfo | null = null;
  @State private artistInfo: SonicoreArtistInfo | null = null;
  @State private total: number = 0;
  @State private busy: boolean = false;
  @State private message: string = '';
  @State private headerOffset: number = 0;
  @State private expandedHeight: number = 144;
  private currentPage: number = 0;
  private disposed: boolean = false;

  aboutToAppear(): void {
    this.loadPage(1);
  }

  aboutToDisappear(): void {
    this.disposed = true;
  }

  private async loadPage(page: number): Promise<void> {
    const params = this.params;
    if (!params || this.busy || this.disposed) { return; }
    this.busy = true;
    this.message = '';
    try {
      const path = `data/${params.collectionType}/${encodeURIComponent(params.collection.id)}` +
        `?page=${page}&per_page=${DETAIL_PAGE_SIZE}`;
      const result = await withSonicoreSession<SonicoreCollectionDetail>(this.serverAddress, (auth: SonicoreSession) =>
        SonicoreClient.collectionTracks(this.serverAddress, auth.token, path));
      if (this.disposed) { return; }
      this.albumInfo = result.album ?? null;
      this.artistInfo = result.artist ?? null;
      this.tracks = page > 1 ? this.tracks.concat(result.items) : result.items;
      this.currentPage = page;
      this.total = result.total;
    } catch (error) {
      if (!this.disposed) {
        this.message = error instanceof Error ? error.message : sonicoreString($r('app.string.err_library'));
      }
    } finally {
      if (!this.disposed) { this.busy = false; }
    }
  }

  private artistRole(): ResourceStr {
    const roles = this.artistInfo?.roles ?? [];
    const role = roles.includes('performer') ? 'performer' : (roles[0] ?? '');
    switch (role) {
      case 'performer': return $r('app.string.role_performer');
      case 'composer': return $r('app.string.role_composer');
      case 'lyricist': return $r('app.string.role_lyricist');
      case 'arranger': return $r('app.string.role_arranger');
      case 'album_artist': return $r('app.string.role_album_artist');
      case 'producer': return $r('app.string.role_producer');
      case 'conductor': return $r('app.string.role_conductor');
      case 'remixer': return $r('app.string.role_remixer');
      default: return role;
    }
  }

  @Builder
  private pinnedHeader() {
    Column() {
      this.detailHeader()
    }.width('100%').padding({ left: 18, right: 18 }).clip(true)
      .onAreaChange((_oldArea: Area, area: Area) => {
        this.expandedHeight = Math.max(40, Math.min(240, (Number(area.width) - 48) / 2));
        this.headerOffset = Math.min(this.headerOffset, this.expandedHeight - 40);
      })
  }

  private consumeHeaderScroll(offset: number, position: number): number {
    const available = offset < 0 ? Math.min(0, offset + Math.max(0, position)) : offset;
    const next = Math.max(0, Math.min(this.expandedHeight - 40, this.headerOffset + available));
    const consumed = next - this.headerOffset;
    if (consumed !== 0) { this.headerOffset = next; }
    return offset - consumed;
  }

  private collapseProgress(): number {
    return Math.min(1, this.headerOffset / Math.max(1, this.expandedHeight - 40));
  }

  @Builder
  private detailHeader() {
    Row({ space: 12 }) {
      Column() {
        SonicoreArtwork({ serverAddress: this.serverAddress, largeCover: true,
          coverId: this.albumInfo?.cover_image_id ?? this.artistInfo?.cover_image_id ??
            this.params?.collection.cover_image_id ?? '' })
      }.width(this.expandedHeight * Math.max(0, 1 - this.collapseProgress() / 0.8)).clip(true)
      Column() {
        Text(this.albumInfo?.title ?? this.artistInfo?.name ?? this.params?.collection.title ??
          this.params?.collection.name ?? '')
          .fontSize(20 - 4 * this.collapseProgress()).fontWeight(FontWeight.Bold).fontColor('#14251F').maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Column({ space: 4 }) {
        if (this.albumInfo) {
          if (this.albumInfo.artist) { Text(this.albumInfo.artist).fontSize(14).fontColor('#52665D') }
          Text((this.albumInfo.year > 0 ? `${this.albumInfo.year} \u00b7 ` : '') +
            sonicoreString($r('app.string.track_count'), this.total)).fontSize(14).fontColor('#52665D')
        } else if (this.artistInfo) {
          if (this.artistInfo.country) { Text(this.artistInfo.country).fontSize(14).fontColor('#52665D') }
          if (this.artistInfo.roles?.length) { Text(this.artistRole()).fontSize(14).fontColor('#52665D') }
          Text($r('app.string.track_count', this.total)).fontSize(14).fontColor('#52665D')
        }
        }.width('100%').alignItems(HorizontalAlign.Start).clip(true)
          .constraintSize({ maxHeight: 84 * Math.max(0, 1 - Math.max(0, this.collapseProgress() - 0.35) / 0.6) })
          .opacity(Math.max(0, 1 - Math.max(0, this.collapseProgress() - 0.35) / 0.6))
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%').height(this.expandedHeight - this.headerOffset).clip(true)
  }

  @Builder
  private listStatus() {
    if (this.busy) {
      Row() {
        SonicoreListSpinner()
      }.width('100%').justifyContent(FlexAlign.Center)
    } else if (this.message || !this.total) {
      Text(this.message || $r('app.string.no_results')).fontColor(this.message ? '#A42121' : '#52665D')
    }
  }

  build() {
    Column() {
      SonicoreTrackList({ tracks: this.tracks, serverAddress: this.serverAddress, scrollTail: this.scrollTail,
        listHeader: () => { this.pinnedHeader() },
        listFooter: () => { this.listStatus() },
        consumeListScroll: (offset: number, position: number) => this.consumeHeaderScroll(offset, position),
        allowHeaderOverscroll: true,
        onListEnd: () => {
          if (this.currentPage * DETAIL_PAGE_SIZE < this.total) { this.loadPage(this.currentPage + 1); }
        },
        trackContext: this.params?.collectionType ?? '', gridLayout: this.gridLayout,
        enableTrackMenu: true, onQueue: this.onQueue,
        registerSelectionBack: this.registerSelectionBack,
        onPlay: (id: string) => { this.onPlay(this.tracks, id); } }).layoutWeight(1)
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }
}
