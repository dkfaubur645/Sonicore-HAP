import { SonicoreClient, SonicoreSession, SonicoreTrack, SonicoreTrackAlbum, SonicoreTrackPage } from '../server/SonicoreClient';
import { withSonicoreSession } from '../server/SonicoreSessions';
import { SonicoreCatalogSearch, SonicoreCollection, SonicoreCollectionPage } from '../server/SonicoreClient';
import { SonicoreArtwork, SonicoreTrackList } from './SonicoreTrackList';
import { SonicoreMusicDetail, SonicoreMusicDetailParams } from './SonicoreMusicDetail';
import { sonicoreString } from '../SonicoreStrings';
import { SonicoreListSpinner } from './SonicoreListSpinner';

const LIBRARY_PAGE_SIZE: number = 20;

@Component
export struct SonicoreLibrary {
  @Prop serverAddress: string = '';
  @Prop scrollTail: number = 0;
  onPlay: (tracks: SonicoreTrack[], trackId: string) => void = () => {};
  onQueue: (tracks: SonicoreTrack[]) => Promise<number> = async () => 0;
  onOpenSettings: () => void = () => {};
  registerBackHandler: (handler: () => boolean) => void = () => {};
  private rootSelectionBack: (() => boolean) | undefined;
  private detailSelectionBack: (() => boolean) | undefined;
  @State private tracks: SonicoreTrack[] = [];
  @State private searchText: string = '';
  @State private searchRowHeight: number = 32;
  @State private appliedSearch: string = '';
  @State private currentPage: number = 1;
  @State private total: number = 0;
  @State private busy: boolean = false;
  @State private refreshing: boolean = false;
  @State private message: string = '';
  @State private tab: string = 'tracks';
  @State private collections: SonicoreCollection[] = [];
  @State private detailOpen: boolean = false;
  @State private albumTable: boolean = false;
  @State private artistTable: boolean = false;
  @State private trackTable: boolean = false;
  private revision: number = 0;
  private searchTimer: number = -1;
  private contentScroller: Scroller = new Scroller();
  private detailStack: NavPathStack = new NavPathStack();

  aboutToAppear(): void {
    this.registerBackHandler((): boolean => this.handleContentBack());
    this.load(1, '');
  }
  aboutToDisappear(): void {
    this.registerBackHandler((): boolean => false);
    this.cancelSearch();
    this.revision++;
  }

  private cancelSearch(): void {
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
  }

  private scheduleSearch(text: string): void {
    this.searchText = text;
    this.popDetail();
    this.cancelSearch();
    this.revision++;
    this.refreshing = false;
    this.busy = true;
    this.message = '';
    this.searchTimer = setTimeout(() => { this.load(1, this.searchText.trim()); }, 300);
  }

  private nextPage(): void {
    if (!this.detailOpen && !this.busy && !this.refreshing &&
      this.currentPage * LIBRARY_PAGE_SIZE < this.total) {
      this.load(this.currentPage + 1, this.appliedSearch);
    }
  }

  private async refreshRoot(): Promise<void> {
    if (this.refreshing || this.detailOpen || this.contentScroller.currentOffset().yOffset > 0) { return; }
    await this.load(1, this.searchText.trim(), true);
  }

  private async load(page: number, search: string, refresh: boolean = false): Promise<void> {
    this.cancelSearch();
    const revision = ++this.revision;
    const tab = this.tab;
    const append = page > 1;
    this.busy = true;
    this.refreshing = refresh;
    this.message = '';
    if (!append) {
      if (!refresh) { this.contentScroller.scrollEdge(Edge.Top); }
      this.tracks = [];
      this.collections = [];
      this.total = 0;
      this.currentPage = page;
    }
    this.appliedSearch = search;
    try {
      const paging = `page=${page}&per_page=${LIBRARY_PAGE_SIZE}`;
      const query = encodeURIComponent(search);
      if (tab === 'tracks') {
        const result = await withSonicoreSession<SonicoreTrackPage>(this.serverAddress, (auth: SonicoreSession) =>
          SonicoreClient.listTracks(this.serverAddress, auth.token, `data/tracks?${paging}&q=${query}`));
        if (revision !== this.revision) { return; }
        this.tracks = append ? this.tracks.concat(result.items) : result.items;
        this.currentPage = page;
        this.total = result.total;
      } else {
        const result = await withSonicoreSession<SonicoreCollectionPage>(this.serverAddress,
          async (auth: SonicoreSession): Promise<SonicoreCollectionPage> => {
            if (!search) {
              return SonicoreClient.request<SonicoreCollectionPage>(this.serverAddress, auth.token,
                `data/${tab}?${paging}`);
            }
            const matches = await SonicoreClient.request<SonicoreCatalogSearch>(this.serverAddress, auth.token,
              `data/search?q=${query}`);
            const items = (tab === 'albums' ? matches.albums : matches.artists) ?? [];
             return { items: items.slice((page - 1) * LIBRARY_PAGE_SIZE, page * LIBRARY_PAGE_SIZE), total: items.length };
          });
        if (revision !== this.revision) { return; }
        const items = result.items ?? [];
        this.collections = append ? this.collections.concat(items) : items;
        this.currentPage = page;
        this.total = result.total;
      }
    } catch (error) {
      if (revision === this.revision) {
        this.message = error instanceof Error ? error.message : sonicoreString($r('app.string.err_library'));
      }
    } finally {
      if (revision === this.revision) {
        this.busy = false;
        this.refreshing = false;
      }
    }
  }

  private switchTab(tab: string): void {
    const popped = this.popDetail();
    if (popped && tab === this.tab) { return; }
    this.tab = tab;
    this.load(1, this.searchText.trim());
  }

  private openDetail(item: SonicoreCollection): void {
    if (this.detailStack.size() > 0) { return; }
    const params: SonicoreMusicDetailParams = { collection: item, collectionType: this.tab };
    this.detailOpen = true;
    this.detailStack.pushPath({ name: 'SonicoreMusicDetail', param: params });
  }

  private handleContentBack(): boolean {
    return this.detailOpen ? (this.detailSelectionBack?.() ?? false) || this.popDetail() :
      (this.rootSelectionBack?.() ?? false);
  }

  private popDetail(): boolean {
    if (this.detailStack.size() === 0) { return false; }
    this.detailOpen = false;
    this.detailStack.pop();
    return true;
  }

  private tableMode(): boolean {
    if (this.tab === 'tracks' || this.detailOpen) { return this.trackTable; }
    return this.tab === 'albums' ? this.albumTable : this.artistTable;
  }

  private toggleCollectionLayout(): void {
    if (this.tab === 'tracks' || this.detailOpen) { this.trackTable = !this.trackTable; }
    else if (this.tab === 'albums') { this.albumTable = !this.albumTable; }
    else { this.artistTable = !this.artistTable; }
  }

  private collectionMetadata(item: SonicoreCollection): string {
    if (this.tab === 'albums') { return item.artist?.name || item.artist?.artist?.name || ''; }
    return (item.albums ?? []).map((album: SonicoreTrackAlbum): string => album.title ?? '').filter((title: string): boolean =>
      title.length > 0).join(' / ');
  }

  @Builder
  private detailDestination(name: string, param: Object) {
    if (name === 'SonicoreMusicDetail') {
      NavDestination() {
        SonicoreMusicDetail({ params: param as SonicoreMusicDetailParams, serverAddress: this.serverAddress,
           gridLayout: this.trackTable, onQueue: this.onQueue, scrollTail: this.scrollTail,
           registerSelectionBack: (handler: (() => boolean) | undefined) => { this.detailSelectionBack = handler; },
          onPlay: (tracks: SonicoreTrack[], id: string): void => { this.onPlay(tracks, id); } })
      }.hideTitleBar(true).mode(NavDestinationMode.DIALOG)
        .systemTransition(NavigationSystemTransitionType.SLIDE_RIGHT)
        .backgroundColor('#E9F0EC').onBackPressed((): boolean => this.handleContentBack())
    }
  }

  @Builder
  private collectionCard(item: SonicoreCollection) {
    Button({ type: ButtonType.Normal }) {
      if (this.tab === 'albums' ? this.albumTable : this.artistTable) {
        Column({ space: 4 }) {
          SonicoreArtwork({ serverAddress: this.serverAddress, coverId: item.cover_image_id ?? '', largeCover: true })
          Text(item.title || item.name || '').fontSize(16).fontColor('#14251F').maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.collectionMetadata(item)).fontSize(13).fontColor('#52665D').maxLines(1).height(20)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }.width('100%').alignItems(HorizontalAlign.Start)
      } else {
       Row({ space: 8 }) {
          SonicoreArtwork({ serverAddress: this.serverAddress, coverId: item.cover_image_id ?? '',
            roundCover: this.tab === 'artists' })
          Column({ space: 4 }) {
            Text(item.title || item.name || '').fontSize(15).fontColor('#14251F').maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.collectionMetadata(item)) {
              Text(this.collectionMetadata(item)).fontSize(13).fontColor('#52665D').maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.width('100%')
      }
    }.width('100%').padding(8).borderRadius(8).backgroundColor('#FFFFFF')
      .enabled(!this.busy).onClick(() => { this.openDetail(item); })
  }

  @Builder
  private searchTab(label: Resource, tab: string) {
    Button({ type: ButtonType.Normal }) {
      Column() {
        Text(label).height(26).fontSize(15).margin({ bottom: 3 })
          .fontColor(this.tab === tab ? '#13654C' : '#52665D')
          .fontWeight(this.tab === tab ? FontWeight.Bold : FontWeight.Medium)
        Row().width('100%').height(3).backgroundColor('#16845F')
          .visibility(this.tab === tab ? Visibility.Visible : Visibility.Hidden)
      }.width('100%').padding({ left: 18, right: 18 })
    }.layoutWeight(1).height(32).padding(0).borderRadius(0).backgroundColor(Color.Transparent)
      .accessibilitySelected(this.tab === tab).onClick(() => { this.switchTab(tab); })
  }

  @Builder
  private refreshIndicator() {
    Column() {
      SonicoreListSpinner()
    }.width('100%').height(48).justifyContent(FlexAlign.Center).hitTestBehavior(HitTestMode.None)
  }

  @Builder
  private listStatus() {
    if (!this.refreshing) {
      if (this.busy) {
        Row() {
          SonicoreListSpinner()
        }.width('100%').justifyContent(FlexAlign.Center)
      } else if (this.message || !this.total) {
        Text(this.message || $r('app.string.no_results'))
          .fontColor(this.message ? '#A42121' : '#52665D')
      }
    }
  }

  @Builder
  private rootList() {
    Column() {
      Refresh({ refreshing: this.refreshing, builder: this.refreshIndicator }) {
         if (this.tab === 'tracks') {
             SonicoreTrackList({ tracks: this.tracks, serverAddress: this.serverAddress,
                refreshScroll: true, scrollTail: this.scrollTail,
                listFooter: () => { this.listStatus() },
               scrollController: this.contentScroller, onListEnd: () => { this.nextPage(); },
               trackContext: '', gridLayout: this.trackTable, enableTrackMenu: true, onQueue: this.onQueue,
               registerSelectionBack: (handler: (() => boolean) | undefined) => { this.rootSelectionBack = handler; },
               onPlay: (id: string) => { this.onPlay(this.tracks, id); } })
                .height('100%')
         } else {
           Scroll(this.contentScroller) {
          Column({ space: 6 }) {
            if (this.tab === 'albums' ? this.albumTable : this.artistTable) {
              GridRow({ columns: 2, gutter: 8 }) {
                ForEach(this.collections, (item: SonicoreCollection) => {
                  GridCol() { this.collectionCard(item) }
                }, (item: SonicoreCollection): string => item.id)
              }.width('100%')
            } else {
              ForEach(this.collections, (item: SonicoreCollection) => {
                this.collectionCard(item)
              }, (item: SonicoreCollection): string => item.id)
            }
            this.listStatus()
          }.width('100%').padding({ left: 18, right: 18, bottom: this.scrollTail })
        }.align(Alignment.Top).width('100%').height('100%').scrollBar(BarState.Auto)
          .edgeEffect(EdgeEffect.None, { alwaysEnabled: true })
          .nestedScroll({ scrollForward: NestedScrollMode.PARENT_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
          .onReachEnd(() => { this.nextPage(); })
          }
      }.width('100%').layoutWeight(1)
        .pullToRefresh(!this.detailOpen)
        .onRefreshing(() => { this.refreshRoot(); })
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Button() {
          Image($r('app.media.library_menu')).width(24).height(24)
        }.width(40).height(32).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText($r('app.string.settings')).onClick(() => { this.onOpenSettings(); })
          Search({ value: this.searchText, placeholder: this.tab === 'tracks' ? $r('app.string.search_songs') :
            this.tab === 'albums' ? $r('app.string.search_albums') : $r('app.string.search_artists') })
            .layoutWeight(1).height(32).textFont({ size: 14 }).placeholderFont({ size: 14 })
            .onChange((text: string) => { this.scheduleSearch(text); })
            .onSubmit((text: string) => { this.searchText = text; this.popDetail(); this.load(1, text.trim()); })
        Button() {
          Image(this.tableMode() ? $r('app.media.library_table') : $r('app.media.library_list')).width(24).height(24)
        }.width(40).height(32).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText(this.tableMode() ? $r('app.string.grid_view') : $r('app.string.list_view'))
          .onClick(() => { this.toggleCollectionLayout(); })
       }.width('100%').padding({ left: 18, right: 18 })
         .onSizeChange((_previous: SizeOptions, current: SizeOptions) => {
           const measuredHeight = Number(current.height);
           if (Number.isFinite(measuredHeight) && measuredHeight > 0) {
             this.searchRowHeight = measuredHeight;
           }
         })
       Row() {
        this.searchTab($r('app.string.songs'), 'tracks')
        this.searchTab($r('app.string.albums'), 'albums')
        this.searchTab($r('app.string.artists'), 'artists')
      }.width('100%').padding({ left: 18, right: 18 })
       Navigation(this.detailStack) {
         this.rootList()
       }.mode(NavigationMode.Stack).hideTitleBar(true).hideToolBar(true)
         .navDestination(this.detailDestination).width('100%').layoutWeight(1)
       }.width('100%').height('100%')
          .padding({ top: Math.max(0, 10 - Math.max(0, this.searchRowHeight - 32) / 2) })
         .alignItems(HorizontalAlign.Start)
  }
}
