import { SonicoreClient, SonicoreCollection, SonicoreCollectionPage, SonicoreSession } from '../server/SonicoreClient';
import { withSonicoreSession } from '../server/SonicoreSessions';
import { sonicoreString } from '../SonicoreStrings';
import { SonicoreListSpinner } from './SonicoreListSpinner';

@CustomDialog
struct SonicoreCreatePlaylistDialog {
  controller: CustomDialogController;
  savePlaylist: (name: string) => Promise<void> = async () => {};
  onCreated: () => void = () => {};
  @State private playlistName: string = '';
  @State private saving: boolean = false;
  @State private failed: boolean = false;

  private async submit(): Promise<void> {
    const name = this.playlistName.trim();
    if (!name || this.saving) { return; }
    this.saving = true;
    this.failed = false;
    try {
      await this.savePlaylist(name);
    } catch (_) {
      this.failed = true;
      return;
    } finally {
      this.saving = false;
    }
    this.controller.close();
    this.onCreated();
  }

  build() {
    Column({ space: 12 }) {
      Text($r('app.string.create_playlist')).fontSize(20).fontWeight(FontWeight.Bold)
      TextInput({ text: this.playlistName, placeholder: $r('app.string.playlist_name') })
        .enabled(!this.saving).onChange((name: string) => {
          this.playlistName = name;
          this.failed = false;
        })
      if (this.failed) { Text($r('app.string.err_create_playlist')).fontColor('#A42121') }
      Row({ space: 8 }) {
        Button($r('app.string.cancel')).layoutWeight(1).enabled(!this.saving)
          .onClick(() => { this.controller.close(); })
        Button($r('app.string.create_playlist')).layoutWeight(1)
          .enabled(!this.saving && this.playlistName.trim().length > 0)
          .onClick(() => { this.submit(); })
      }.width('100%')
    }.width('100%').padding(20)
  }
}

@Component
export struct SonicorePlaylistPicker {
  @Prop serverAddress: string = '';
  @Prop trackIds: string[] = [];
  onDone: () => void = () => {};
  @State private playlists: SonicoreCollection[] = [];
  @State private selectedIds: string[] = [];
  @State private completedIds: string[] = [];
  @State private loadFailed: boolean = false;
  @State private loading: boolean = true;
  @State private adding: boolean = false;
  @State private addMessage: ResourceStr = '';
  private active: boolean = false;
  private createDialog: CustomDialogController = new CustomDialogController({
    builder: SonicoreCreatePlaylistDialog({
      savePlaylist: async (name: string): Promise<void> => {
        const address = this.serverAddress;
        const body = JSON.stringify({ name, track_ids: this.trackIds });
        await withSonicoreSession<Object>(address, (auth: SonicoreSession) =>
          SonicoreClient.request<Object>(address, auth.token, 'user/playlists', body));
      },
      onCreated: () => { this.finish(); }
    }),
    autoCancel: false
  });

  aboutToAppear(): void {
    this.active = true;
    this.loadPlaylists();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.createDialog.close();
  }

  private async loadPlaylists(): Promise<void> {
    const address = this.serverAddress;
    try {
      const result = await withSonicoreSession<SonicoreCollectionPage>(address, (auth: SonicoreSession) =>
        SonicoreClient.request<SonicoreCollectionPage>(address, auth.token, 'user/playlists'));
      if (this.active) { this.playlists = result.items ?? []; }
    } catch (_) {
      if (this.active) { this.loadFailed = true; }
    } finally {
      if (this.active) { this.loading = false; }
    }
  }

  private missingTracks(playlist: SonicoreCollection): string[] {
    const existing = new Set<string>(playlist.track_ids ?? []);
    return this.trackIds.filter((id: string): boolean => !existing.has(id));
  }

  private alreadyAdded(playlist: SonicoreCollection): boolean {
    return this.completedIds.includes(playlist.id) || !this.missingTracks(playlist).length;
  }

  private togglePlaylist(id: string): void {
    this.selectedIds = this.selectedIds.includes(id) ?
      this.selectedIds.filter((selected: string): boolean => selected !== id) : this.selectedIds.concat([id]);
    this.addMessage = '';
  }

  private finish(): void {
    if (!this.active) { return; }
    this.getUIContext().getPromptAction().showToast({ message: $r('app.string.added_playlist') });
    this.onDone();
  }

  private async addSelected(): Promise<void> {
    if (this.adding || !this.selectedIds.length) { return; }
    const address = this.serverAddress;
    const targets = this.playlists.filter((item: SonicoreCollection): boolean => this.selectedIds.includes(item.id));
    const failed: string[] = [];
    const completed: string[] = [];
    this.adding = true;
    this.addMessage = '';
    for (const item of targets) {
      const ids = this.missingTracks(item);
      try {
        await withSonicoreSession<Object>(address, (auth: SonicoreSession) =>
          SonicoreClient.request<Object>(address, auth.token,
            `user/playlists/${encodeURIComponent(item.id)}/tracks/add`, JSON.stringify({ track_ids: ids })));
        completed.push(item.id);
      } catch (_) {
        failed.push(item.id);
      }
    }
    if (!this.active) { return; }
    this.adding = false;
    this.completedIds = this.completedIds.concat(completed);
    this.selectedIds = failed;
    if (!failed.length) {
      this.finish();
    } else {
      this.addMessage = completed.length ? sonicoreString($r('app.string.partial_add_playlist'),
        completed.length, failed.length) : $r('app.string.err_add_playlist');
    }
  }

  @Builder
  private playlistCard(item: SonicoreCollection) {
    Button() {
      Row({ space: 12 }) {
        Image($r('app.media.menu_playlist')).width(20).height(20)
        Text(this.alreadyAdded(item) ? $r('app.string.playlist_already_added', item.name ?? item.id) :
          (item.name ?? item.id)).fontSize(16).fontColor('#14251F').maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
        Text(this.alreadyAdded(item) || this.selectedIds.includes(item.id) ? '\u2713' : '')
          .fontSize(18).fontWeight(FontWeight.Bold).fontColor('#13654C').width(22)
      }.width('100%').padding({ left: 14, right: 14 })
    }.width('100%').height(52).borderRadius(12)
      .backgroundColor(this.selectedIds.includes(item.id) ? '#D1E8DD' : '#EDF3EF')
      .accessibilitySelected(this.selectedIds.includes(item.id))
      .enabled(!this.adding && !this.alreadyAdded(item))
      .onClick(() => { this.togglePlaylist(item.id); })
  }

  build() {
    Column({ space: 12 }) {
      Text($r('app.string.add_playlist')).fontSize(20).fontWeight(FontWeight.Bold)
      Scroll() {
        Column({ space: 8 }) {
          if (this.loading) {
            SonicoreListSpinner()
          } else if (this.loadFailed || !this.playlists.length) {
            Text(this.loadFailed ? $r('app.string.err_playlists') :
              $r('app.string.no_playlists')).fontColor('#52665D')
          }
          ForEach(this.playlists, (item: SonicoreCollection) => {
            this.playlistCard(item)
          }, (item: SonicoreCollection): string => item.id)
        }.width('100%').padding({ left: 18, right: 18 })
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
      if (this.addMessage) { Text(this.addMessage).fontColor('#A42121').padding({ left: 18, right: 18 }) }
      Row({ space: 10 }) {
        Button($r('app.string.create_playlist')).layoutWeight(1)
          .enabled(!this.loading && !this.adding && this.trackIds.length > 0)
          .onClick(() => { this.createDialog.open(); })
        Button(this.adding ? $r('app.string.loading') : $r('app.string.add_selected_playlists')).layoutWeight(1)
          .enabled(!this.adding && this.selectedIds.length > 0)
          .onClick(() => { this.addSelected(); })
      }.width('100%').padding({ left: 18, right: 18 })
    }.width('100%').height('100%').padding({ top: 18, bottom: 18 })
  }
}
