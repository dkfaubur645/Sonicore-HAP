import { SonicoreAdminAccountError, SonicoreAdminClient, SonicoreAdminItem, SonicoreAdminJukebox,
  SonicoreAdminNetworkBody, SonicoreAdminNetworkUpdate, SonicoreAdminSourceBody, SonicoreAdminSourceUpdate,
  SonicoreAdminSystemBody, SonicoreAdminSystemUpdate, SonicoreAdminWarning,
  isSonicoreAdminPublicUrl, sonicoreAdminSeverityLabel } from '../server/SonicoreAdmin';
import { SonicoreAdministratorRequiredError, SonicoreUnauthorizedError } from '../server/SonicoreClient';
import { isSelectedSonicoreAccount, watchSonicoreSessions } from '../server/SonicoreSessions';
import { sonicoreString } from '../SonicoreStrings';
import { SonicoreListSpinner } from './SonicoreListSpinner';
import { SonicoreAdminDirectories, SonicoreAdminDirectory, SonicoreAdminLibrary, SonicoreAdminScanMode,
  SonicoreAdminScanStatus } from '../server/SonicoreAdmin';

interface SonicoreAdminLibraryCard {
  library: SonicoreAdminLibrary;
  scan?: SonicoreAdminScanStatus;
  statusUnavailable: boolean;
}

const SONICORE_DEFAULT_LIBRARY_PATH = '/opt/sonicore/music';

@Component
export struct SonicoreServerAdmin {
  @Prop serverAddress: string = '';
  @Prop accountId: string = '';
  onBack: () => void = () => {};
  @State private selectedTab: number = 0;
  @State private entries: SonicoreAdminItem[] = [];
  @State private busy: boolean = true;
  @State private blocked: string = '';
  @State private failure: string = '';
  @State private errorDismissed: boolean = false;
  @State private systemSettings?: SonicoreAdminSystemBody = undefined;
  @State private warnings: SonicoreAdminWarning[] = [];
  @State private warningsBusy: boolean = true;
  @State private warningsFailed: boolean = false;
  @State private jukeboxes: SonicoreAdminJukebox[] = [];
  @State private jukeboxBusy: boolean = true;
  @State private jukeboxFailed: boolean = false;
  @State private savingSystem: boolean = false;
  @State private savingSettings: boolean = false;
  @State private sourceSettings?: SonicoreAdminSourceBody = undefined;
  @State private networkSettings?: SonicoreAdminNetworkBody = undefined;
  @State private mbEnabled: boolean = false;
  @State private mbRate: string = '';
  @State private mbUrl: string = '';
  @State private neEnabled: boolean = false;
  @State private neRate: string = '';
  @State private globalUrlDraft: string = '';
  @State private githubUrlDraft: string = '';
  @State private tokenDraft: string = '';
  @State private confirmTokenClear: boolean = false;
  @State private libraryCards: SonicoreAdminLibraryCard[] = [];
  @State private librarySaving: boolean = false;
  @State private libraryAdding: boolean = false;
  @State private libraryNameDraft: string = '';
  @State private libraryPathDraft: string = SONICORE_DEFAULT_LIBRARY_PATH;
  @State private libraryMenuId: string = '';
  @State private libraryActionShown: boolean = false;
  @State private libraryActionKind: string = '';
  @State private libraryTarget?: SonicoreAdminLibrary = undefined;
  @State private libraryScanMode: SonicoreAdminScanMode = 'missing';
  @State private libraryActionError: string = '';
  @State private libraryCreateError: string = '';
  @State private libraryBrowsing: boolean = false;
  @State private libraryDirectoryDraft: string = '';
  @State private libraryDirectoryBusy: boolean = false;
  @State private libraryDirectoryError: string = '';
  @State private libraryDirectories?: SonicoreAdminDirectories = undefined;
  private libraryTimer: number = -1;
  private libraryDirectoryRequest: number = 0;
  private logLevels: string[] = ['debug', 'info', 'warn', 'error'];
  private active: boolean = false;
  private generation: number = 0;
  private unwatch?: () => void;

  aboutToAppear(): void {
    this.active = true;
    this.unwatch = watchSonicoreSessions((address: string): void => {
      if (address === this.serverAddress && !isSelectedSonicoreAccount(address, this.accountId)) {
        this.generation++;
        this.entries = [];
        this.block($r('app.string.admin_account_changed'));
      }
    });
    this.load(0);
  }

  aboutToDisappear(): void {
    this.active = false;
    this.generation++;
    this.tokenDraft = '';
    this.resetSettings();
    this.resetLibraries();
    this.unwatch?.();
  }

  private block(message: Resource): void {
    this.errorDismissed = false;
    this.tokenDraft = '';
    this.confirmTokenClear = false;
    this.systemSettings = undefined;
    this.resetSettings();
    this.resetLibraries();
    this.warnings = [];
    this.jukeboxes = [];
    this.blocked = sonicoreString(message);
  }

  private handleAccessError(error: Object): boolean {
    if (error instanceof SonicoreAdministratorRequiredError) {
      this.block($r('app.string.admin_required'));
      return true;
    }
    if (error instanceof SonicoreAdminAccountError) {
      this.block($r('app.string.admin_account_changed'));
      return true;
    }
    return false;
  }

  private current(generation: number): boolean {
    return this.active && !this.blocked && generation === this.generation;
  }

  private resetSettings(): void {
    this.sourceSettings = undefined;
    this.networkSettings = undefined;
    this.mbEnabled = false;
    this.mbRate = '';
    this.mbUrl = '';
    this.neEnabled = false;
    this.neRate = '';
    this.globalUrlDraft = '';
    this.githubUrlDraft = '';
  }

  private acceptSource(settings: SonicoreAdminSourceBody, musicbrainz: boolean, netease: boolean): void {
    this.sourceSettings = settings;
    if (musicbrainz) {
      this.mbEnabled = settings.musicbrainz.enabled === true;
      this.mbRate = settings.musicbrainz.rate_limit ?? '';
      this.mbUrl = settings.musicbrainz.api_url ?? '';
    }
    if (netease) {
      this.neEnabled = settings.netease.enabled === true;
      this.neRate = settings.netease.rate_limit ?? '';
    }
  }

  private acceptNetwork(settings: SonicoreAdminNetworkBody, global: boolean, github: boolean): void {
    this.networkSettings = settings;
    if (global) { this.globalUrlDraft = settings.globalUrl; }
    if (github) { this.githubUrlDraft = settings.githubUrl; }
  }

  private async load(tab: number): Promise<void> {
    if (!this.active || this.blocked) { return; }
    if (tab === 1) {
      this.loadLibraries(true);
      return;
    }
    if (this.selectedTab === 1) { this.resetLibraries(); }
    const generation = ++this.generation;
    const address = this.serverAddress;
    if (this.selectedTab !== tab) { this.entries = []; }
    this.selectedTab = tab;
    this.errorDismissed = false;
    this.failure = '';
    this.busy = true;
    this.tokenDraft = '';
    this.confirmTokenClear = false;
    this.resetSettings();
    if (tab === 0) {
      this.loadWarnings(false);
      this.loadJukeboxes(generation);
    }
    try {
      if (tab === 0) {
        const settings = await SonicoreAdminClient.run<SonicoreAdminSystemBody>(address, this.accountId,
          (token: string): Promise<SonicoreAdminSystemBody> => SonicoreAdminClient.systemSettings(address, token));
        if (this.current(generation)) { this.systemSettings = settings; }
      } else if (tab === 3) {
        if (!address.startsWith('https://')) { return; }
        const settings = await SonicoreAdminClient.run<SonicoreAdminSourceBody>(address, this.accountId,
          (token: string): Promise<SonicoreAdminSourceBody> => SonicoreAdminClient.sourceSettings(address, token));
        if (this.current(generation)) { this.acceptSource(settings, true, true); }
      } else if (tab === 5) {
        if (!address.startsWith('https://')) { return; }
        const settings = await SonicoreAdminClient.run<SonicoreAdminNetworkBody>(address, this.accountId,
          (token: string): Promise<SonicoreAdminNetworkBody> => SonicoreAdminClient.networkSettings(address, token));
        if (this.current(generation)) { this.acceptNetwork(settings, true, true); }
      } else {
        const entries = await SonicoreAdminClient.run<SonicoreAdminItem[]>(address, this.accountId,
          (token: string): Promise<SonicoreAdminItem[]> => SonicoreAdminClient.load(address, token, tab));
        if (this.current(generation)) { this.entries = entries; }
      }
    } catch (error) {
      if (this.current(generation) && !this.handleAccessError(error)) {
        this.errorDismissed = false;
        this.failure = tab !== 0 && tab !== 3 && tab !== 5 && error instanceof Error ? error.message :
          sonicoreString($r('app.string.admin_system_load_failed'));
      }
    } finally {
      if (generation === this.generation) { this.busy = false; }
    }
  }

  private stopLibraryTimer(): void {
    if (this.libraryTimer !== -1) { clearTimeout(this.libraryTimer); }
    this.libraryTimer = -1;
  }

  private resetLibraryForm(): void {
    this.closeLibraryBrowser();
    this.libraryAdding = false;
    this.libraryNameDraft = '';
    this.libraryPathDraft = SONICORE_DEFAULT_LIBRARY_PATH;
    this.libraryCreateError = '';
  }

  private closeLibraryBrowser(): void {
    this.libraryDirectoryRequest++;
    this.libraryBrowsing = false;
    this.libraryDirectoryDraft = '';
    this.libraryDirectoryBusy = false;
    this.libraryDirectories = undefined;
    this.libraryDirectoryError = '';
  }

  private resetLibraries(): void {
    this.stopLibraryTimer();
    this.resetLibraryForm();
    this.libraryCards = [];
    this.libraryMenuId = '';
    this.libraryActionShown = false;
    this.libraryTarget = undefined;
    this.libraryActionError = '';
    this.librarySaving = false;
  }

  private async loadLibraries(manual: boolean): Promise<void> {
    if (!this.active || this.blocked || this.librarySaving) { return; }
    this.stopLibraryTimer();
    const generation = ++this.generation;
    this.selectedTab = 1;
    this.entries = [];
    this.busy = manual;
    if (manual) {
      this.failure = '';
      this.errorDismissed = false;
    }
    const address = this.serverAddress;
    const previous = this.libraryCards;
    let delay = 0;
    try {
      const cards = await SonicoreAdminClient.run<SonicoreAdminLibraryCard[]>(address, this.accountId,
        async (token: string): Promise<SonicoreAdminLibraryCard[]> => {
          const libraries = await SonicoreAdminClient.libraries(address, token);
          return Promise.all<SonicoreAdminLibraryCard>(libraries.map<Promise<SonicoreAdminLibraryCard>>(
            async (library: SonicoreAdminLibrary): Promise<SonicoreAdminLibraryCard> => {
              if (!library.can_scan) { return { library, statusUnavailable: false }; }
              try {
                const scan = await SonicoreAdminClient.libraryScanStatus(address, token, library.id);
                return { library, scan, statusUnavailable: false };
              } catch (error) {
                 if (error instanceof SonicoreUnauthorizedError) { throw new SonicoreUnauthorizedError(error.message); }
                 if (error instanceof SonicoreAdministratorRequiredError) {
                   throw new SonicoreAdministratorRequiredError(error.message);
                 }
                const old = previous.find((card: SonicoreAdminLibraryCard): boolean => card.library.id === library.id);
                return { library, scan: old?.scan, statusUnavailable: true };
              }
            }));
        });
      if (!this.current(generation)) { return; }
      this.libraryCards = cards;
      this.failure = '';
      if (cards.some((card: SonicoreAdminLibraryCard): boolean => !card.statusUnavailable && card.scan?.status === 'running')) {
        delay = 1000;
      } else if (cards.some((card: SonicoreAdminLibraryCard): boolean => card.statusUnavailable)) {
        delay = 10000;
      }
      if (cards.some((card: SonicoreAdminLibraryCard): boolean => !card.statusUnavailable &&
        card.scan?.status !== 'running' && previous.some((old: SonicoreAdminLibraryCard): boolean =>
        old.library.id === card.library.id && old.scan?.status === 'running'))) {
        delay = 1000;
      }
    } catch (error) {
      if (this.current(generation) && !this.handleAccessError(error)) {
        this.failure = error instanceof Error ? error.message : sonicoreString($r('app.string.admin_library_load_failed'));
        this.errorDismissed = false;
        delay = 10000;
      }
    } finally {
      if (this.current(generation)) { this.busy = false; }
      if (delay > 0 && this.current(generation)) {
        this.libraryTimer = setTimeout(() => {
          if (this.current(generation)) { this.loadLibraries(false); }
        }, delay);
      }
    }
  }

  private async browseLibraryDirectories(path: string): Promise<void> {
    if (!this.active || this.blocked || this.selectedTab !== 1 || !this.libraryBrowsing) { return; }
    const request = ++this.libraryDirectoryRequest;
    const address = this.serverAddress;
    const directoryPath = path.trim() || '/';
    this.libraryDirectoryDraft = directoryPath;
    this.libraryDirectoryBusy = true;
    this.libraryDirectoryError = '';
    this.libraryDirectories = undefined;
    try {
      const directories = await SonicoreAdminClient.run<SonicoreAdminDirectories>(address, this.accountId,
        (token: string): Promise<SonicoreAdminDirectories> =>
          SonicoreAdminClient.libraryDirectories(address, token,
            directoryPath.endsWith('/') ? directoryPath : `${directoryPath}/`));
      if (request === this.libraryDirectoryRequest && this.libraryBrowsing) {
        this.libraryDirectories = directories;
        this.libraryDirectoryDraft = directories.current || directoryPath;
      }
    } catch (error) {
      if (request === this.libraryDirectoryRequest && this.libraryBrowsing && !this.handleAccessError(error)) {
        this.libraryDirectoryError = error instanceof Error ? error.message :
          sonicoreString($r('app.string.admin_library_load_failed'));
      }
    } finally {
      if (request === this.libraryDirectoryRequest) { this.libraryDirectoryBusy = false; }
    }
  }

  private browseLibraryParent(): void {
    const current = this.libraryDirectories?.current ?? '';
    const path = current.endsWith('/') ? current.slice(0, -1) : current;
    const separator = path.lastIndexOf('/');
    this.browseLibraryDirectories(separator > 0 ? path.slice(0, separator) : '/');
  }

  private canDeleteLibrary(library: SonicoreAdminLibrary): boolean {
    return this.accountId === `user:${library.owner_id}`;
  }

  private canScanLibrary(library: SonicoreAdminLibrary): boolean {
    const current = this.libraryCards.find((card: SonicoreAdminLibraryCard): boolean => card.library.id === library.id);
    return current?.library.can_scan === true && current?.scan?.status !== 'running';
  }

  private showLibraryAction(kind: string, library: SonicoreAdminLibrary): void {
    this.libraryMenuId = '';
    this.libraryTarget = library;
    this.libraryActionKind = kind;
    this.libraryScanMode = 'missing';
    this.libraryActionError = '';
    this.libraryActionShown = true;
  }

  private libraryActionAvailable(): boolean {
    const target = this.libraryTarget;
    if (!target) { return false; }
    const card = this.libraryCards.find((entry: SonicoreAdminLibraryCard): boolean => entry.library.id === target.id);
    if (!card) { return false; }
    return this.libraryActionKind === 'scan' ? this.canScanLibrary(card.library) : this.canDeleteLibrary(card.library);
  }

  private async mutateLibrary(kind: string): Promise<void> {
    if (!this.active || this.blocked || this.selectedTab !== 1 || this.librarySaving || this.busy) { return; }
    const target = this.libraryTarget;
    const name = this.libraryNameDraft.trim();
    const path = this.libraryPathDraft;
    const mode = this.libraryScanMode;
    if (kind === 'create' ? !this.libraryAdding || !name || !path.trim() :
      !target || !this.libraryActionAvailable()) { return; }
    this.stopLibraryTimer();
    const generation = ++this.generation;
    const address = this.serverAddress;
    this.librarySaving = true;
    if (kind === 'create') { this.libraryCreateError = ''; }
    else { this.libraryActionError = ''; }
    try {
      await SonicoreAdminClient.run<void>(address, this.accountId, (token: string): Promise<void> => {
        if (kind === 'create') { return SonicoreAdminClient.createLibrary(address, token, name, path); }
        if (!target) { return Promise.resolve<void>(undefined); }
        return kind === 'scan' ? SonicoreAdminClient.scanLibrary(address, token, target.id, mode) :
          SonicoreAdminClient.deleteLibrary(address, token, target.id);
      });
      if (!this.current(generation)) { return; }
      if (kind === 'create') { this.resetLibraryForm(); }
      if (target && kind === 'delete') {
        this.libraryCards = this.libraryCards.filter((card: SonicoreAdminLibraryCard): boolean =>
          card.library.id !== target.id);
      }
      if (target && kind === 'scan') {
        this.libraryCards = this.libraryCards.map<SonicoreAdminLibraryCard>((card: SonicoreAdminLibraryCard):
        SonicoreAdminLibraryCard => card.library.id === target.id ?
          { library: card.library, scan: { status: 'running' }, statusUnavailable: false } : card);
      }
      this.libraryActionShown = false;
      this.libraryTarget = undefined;
    } catch (error) {
      if (this.current(generation) && !this.handleAccessError(error)) {
        const message = error instanceof Error ? error.message :
          sonicoreString($r('app.string.admin_library_action_failed'));
        if (kind === 'create') {
          this.libraryCreateError = message;
        } else if (this.libraryActionShown) {
          this.libraryActionError = message;
        } else {
          this.failure = message;
          this.errorDismissed = false;
        }
      }
    } finally {
      if (this.current(generation)) {
        this.librarySaving = false;
        this.loadLibraries(false);
      }
    }
  }

  private async loadWarnings(recheck: boolean): Promise<void> {
    if (!this.active || this.blocked || this.selectedTab !== 0 || (recheck && this.warningsBusy)) { return; }
    const generation = this.generation;
    const address = this.serverAddress;
    this.warningsBusy = true;
    this.warningsFailed = false;
    try {
      const warnings = await SonicoreAdminClient.run<SonicoreAdminWarning[]>(address, this.accountId,
        (token: string): Promise<SonicoreAdminWarning[]> => SonicoreAdminClient.systemWarnings(address, token, recheck));
      if (this.current(generation)) { this.warnings = warnings ?? []; }
    } catch (error) {
      if (this.current(generation) && !this.handleAccessError(error)) {
        this.errorDismissed = false;
        this.warningsFailed = true;
      }
    } finally {
      if (this.current(generation)) { this.warningsBusy = false; }
    }
  }

  private async loadJukeboxes(generation: number): Promise<void> {
    const address = this.serverAddress;
    this.jukeboxBusy = true;
    this.jukeboxFailed = false;
    try {
      const jukeboxes = await SonicoreAdminClient.run<SonicoreAdminJukebox[]>(address, this.accountId,
        (token: string): Promise<SonicoreAdminJukebox[]> => SonicoreAdminClient.jukeboxes(address, token));
      if (this.current(generation)) { this.jukeboxes = jukeboxes; }
    } catch (error) {
      if (this.current(generation) && !this.handleAccessError(error)) {
        this.errorDismissed = false;
        this.jukeboxFailed = true;
      }
    } finally {
      if (this.current(generation)) { this.jukeboxBusy = false; }
    }
  }

  private async saveSystem(update: SonicoreAdminSystemUpdate): Promise<void> {
    if (!this.active || this.blocked || this.selectedTab !== 0 || !this.systemSettings || this.savingSystem) { return; }
    const generation = this.generation;
    const address = this.serverAddress;
    const previousSettings = this.systemSettings;
    this.savingSystem = true;
    this.failure = '';
    this.confirmTokenClear = false;
    if (update.plugins) { this.tokenDraft = ''; }
    this.systemSettings = {
      allow_registration: update.allow_registration ?? previousSettings.allow_registration,
      log: update.log ?? previousSettings.log,
      subsonic: update.subsonic ?? previousSettings.subsonic,
      plugins: previousSettings.plugins
    };
    try {
      const settings = await SonicoreAdminClient.run<SonicoreAdminSystemBody>(address, this.accountId,
        (token: string): Promise<SonicoreAdminSystemBody> => SonicoreAdminClient.updateSystem(address, token, update));
      if (this.current(generation)) { this.systemSettings = settings; }
      else if (this.active && !this.blocked && this.selectedTab === 0) { this.load(0); }
    } catch (error) {
      if (this.current(generation) && !this.handleAccessError(error)) {
        this.systemSettings = previousSettings;
        this.errorDismissed = false;
        this.failure = sonicoreString($r('app.string.admin_system_save_failed'));
      }
    } finally {
      if (this.active) { this.savingSystem = false; }
    }
  }

  private saveLogLevel(index: number): void {
    const level = this.logLevels[index];
    if (level && level !== (this.systemSettings?.log?.level || 'info')) { this.saveSystem({ log: { level } }); }
  }

  private sourceDirty(musicbrainz: boolean): boolean {
    const settings = this.sourceSettings;
    if (!settings) { return false; }
    return musicbrainz ? this.mbEnabled !== (settings.musicbrainz.enabled === true) ||
      this.mbRate !== (settings.musicbrainz.rate_limit ?? '') || this.mbUrl !== (settings.musicbrainz.api_url ?? '') :
      this.neEnabled !== (settings.netease.enabled === true) || this.neRate !== (settings.netease.rate_limit ?? '');
  }

  private validSource(musicbrainz: boolean): boolean {
    return musicbrainz ? (this.mbRate === '' || /^[1-9][0-9]*$/.test(this.mbRate)) &&
      isSonicoreAdminPublicUrl(this.mbUrl, false) : this.neRate === '' || /^[0-9]+$/.test(this.neRate);
  }

  private saveSource(musicbrainz: boolean): void {
    const settings = this.sourceSettings;
    if (!settings || !this.sourceDirty(musicbrainz) || !this.validSource(musicbrainz)) { return; }
    const update: SonicoreAdminSourceUpdate = musicbrainz ? { musicbrainz: {
      enabled: this.mbEnabled !== (settings.musicbrainz.enabled === true) ? this.mbEnabled : undefined,
      rate_limit: this.mbRate !== (settings.musicbrainz.rate_limit ?? '') ? this.mbRate : undefined,
      api_url: this.mbUrl !== (settings.musicbrainz.api_url ?? '') ? this.mbUrl : undefined
    } } : { netease: {
      enabled: this.neEnabled !== (settings.netease.enabled === true) ? this.neEnabled : undefined,
      rate_limit: this.neRate !== (settings.netease.rate_limit ?? '') ? this.neRate : undefined
    } };
    this.saveSettings(3, update);
  }

  private async saveSettings(tab: number, source?: SonicoreAdminSourceUpdate,
    network?: SonicoreAdminNetworkUpdate): Promise<void> {
    if (!this.active || this.blocked || this.busy || this.savingSettings || this.selectedTab !== tab) { return; }
    const generation = this.generation;
    const address = this.serverAddress;
    this.savingSettings = true;
    this.failure = '';
    try {
      if (source && this.sourceSettings) {
        const settings = await SonicoreAdminClient.run<SonicoreAdminSourceBody>(address, this.accountId,
          (token: string): Promise<SonicoreAdminSourceBody> => SonicoreAdminClient.sourceSettings(address, token, source));
        if (this.current(generation)) { this.acceptSource(settings, !!source.musicbrainz, !!source.netease); }
      } else if (network && this.networkSettings) {
        const settings = await SonicoreAdminClient.run<SonicoreAdminNetworkBody>(address, this.accountId,
          (token: string): Promise<SonicoreAdminNetworkBody> => SonicoreAdminClient.networkSettings(address, token, network));
        if (this.current(generation)) {
          this.acceptNetwork(settings, network.proxy_url !== undefined, network.github?.proxy_url !== undefined);
        }
      }
      if (!this.current(generation) && this.active && !this.blocked && this.selectedTab === tab) {
        this.load(tab);
      }
    } catch (error) {
      if (this.current(generation) && !this.handleAccessError(error)) {
        this.errorDismissed = false;
        this.failure = sonicoreString($r('app.string.admin_system_save_failed'));
      }
    } finally {
      this.savingSettings = false;
    }
  }

  private toggleRegistration(): void {
    if (this.systemSettings && !this.busy && !this.savingSystem) {
      this.saveSystem({ allow_registration: this.systemSettings.allow_registration !== true });
    }
  }

  @Builder
  private logLevelMenu() {
    Menu() {
      ForEach(this.logLevels, (level: string, index: number) => {
        MenuItem({ content: level.toUpperCase() })
          .selected(level === (this.systemSettings?.log?.level || 'info'))
          .onClick(() => { this.saveLogLevel(index); })
      }, (level: string): string => level)
    }
  }

  private selectedJukeboxIndex(): number {
    const id = this.systemSettings?.subsonic?.jukebox_id;
    if (!id) { return 0; }
    const index = this.jukeboxes.findIndex((jukebox: SonicoreAdminJukebox): boolean => jukebox.id === id);
    return index < 0 ? -1 : index + 1;
  }

  private jukeboxOptions(): SelectOption[] {
    const options: SelectOption[] = [{ value: $r('app.string.admin_disabled') }];
    for (const jukebox of this.jukeboxes) {
      options.push({ value: `${jukebox.name} · ${jukebox.device_name || sonicoreString($r('app.string.admin_jukebox_no_device'))}` });
    }
    return options;
  }

  private saveJukebox(index: number): void {
    const id = index === 0 ? '' : this.jukeboxes[index - 1]?.id;
    if (id !== undefined && id !== (this.systemSettings?.subsonic?.jukebox_id ?? '')) {
      this.saveSystem({ subsonic: { jukebox_id: id } });
    }
  }

  private hasSystemErrors(): boolean {
    return this.warnings.some((warning: SonicoreAdminWarning): boolean => warning.severity === 'error');
  }

  private isLoading(): boolean {
    return !this.blocked && (this.busy || ((this.selectedTab === 3 || this.selectedTab === 5) && this.savingSettings) ||
      (this.selectedTab === 0 &&
      (this.savingSystem || this.warningsBusy || this.jukeboxBusy)));
  }

  private errorMessage(): string {
    const messages: string[] = [];
    if (this.blocked) { return this.blocked; }
    if (this.failure) { messages.push(this.failure); }
    if (this.selectedTab === 0 && this.warningsFailed) {
      messages.push(sonicoreString($r('app.string.admin_warnings_failed')));
    }
    if (this.selectedTab === 0 && this.jukeboxFailed) {
      messages.push(sonicoreString($r('app.string.admin_jukebox_failed')));
    }
    return messages.join('\n');
  }

  @Builder
  private systemTabLabel() {
    this.adminTabLabel($r('app.string.admin_system'), 0)
  }

  @Builder
  private adminTabLabel(label: Resource, index: number) {
    Column({ space: 4 }) {
      Row({ space: 4 }) {
        Text(label).fontSize(15).fontColor(this.selectedTab === index ? '#13654C' : '#52665D')
          .fontWeight(this.selectedTab === index ? FontWeight.Bold : FontWeight.Medium)
        if (index === 0 && this.hasSystemErrors()) {
          Text('!').fontColor('#A42121').fontWeight(FontWeight.Bold)
            .accessibilityText($r('app.string.admin_severity_error'))
        }
      }
      Row().width(18).height(3).borderRadius(2).backgroundColor('#16845F')
        .visibility(this.selectedTab === index ? Visibility.Visible : Visibility.Hidden)
    }.height('100%').justifyContent(FlexAlign.Center).padding({ left: 12, right: 12 })
  }

  @Builder
  private systemPanel() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text($r('app.string.admin_warnings')).fontWeight(FontWeight.Bold).layoutWeight(1)
        Button($r('app.string.admin_warnings_recheck')).enabled(!this.warningsBusy)
          .onClick(() => { this.loadWarnings(true); })
      }.width('100%')
      if (!this.warningsBusy && !this.warningsFailed && this.warnings.length === 0) {
        Text($r('app.string.admin_warnings_empty')).fontColor('#52665D')
      }
      ForEach(this.warnings, (warning: SonicoreAdminWarning) => {
        Column({ space: 4 }) {
          Text(sonicoreAdminSeverityLabel(warning.severity)).fontWeight(FontWeight.Medium)
            .fontColor(warning.severity === 'error' ? '#A42121' : warning.severity === 'warning' ? '#805600' : '#245C81')
          if (warning.library_id) {
            Text(sonicoreString($r('app.string.admin_warning_library'), warning.library_id)).fontColor('#52665D')
          }
          Text(warning.message).fontColor('#14251F')
        }.width('100%').alignItems(HorizontalAlign.Start).padding(8).backgroundColor('#E9F0EC').borderRadius(8)
      }, (warning: SonicoreAdminWarning): string =>
        `${warning.severity}:${warning.path ?? ''}:${warning.library_id ?? ''}:${warning.message}`)
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14).backgroundColor('#FFFFFF').borderRadius(12)

    Column({ space: 8 }) {
      Text($r('app.string.admin_server_settings')).fontWeight(FontWeight.Bold)
       Column({ space: 6 }) {
       Row({ space: 8 }) {
       Text($r('app.string.admin_registration')).fontWeight(FontWeight.Medium).layoutWeight(1)
      if (this.systemSettings) {
        Toggle({ type: ToggleType.Switch, isOn: this.systemSettings.allow_registration === true })
           .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
      }
       }.width('100%').alignItems(VerticalAlign.Center)
       Text($r('app.string.admin_registration_desc')).fontSize(13).fontColor('#52665D')
       }.width('100%').alignItems(HorizontalAlign.Start).padding(12).backgroundColor('#F1F5F3').borderRadius(10)
         .accessibilityText($r('app.string.admin_registration'))
         .accessibilitySelected(this.systemSettings?.allow_registration === true)
         .enabled(!!this.systemSettings && !this.busy && !this.savingSystem)
         .onClick(() => { this.toggleRegistration(); })
       Column({ space: 6 }) {
       Row({ space: 8 }) {
       Text($r('app.string.admin_log_level')).fontWeight(FontWeight.Medium).layoutWeight(1)
      if (this.systemSettings) {
         Text((this.systemSettings.log?.level || 'info').toUpperCase()).fontSize(14).fontColor('#52665D')
       }
       }.width('100%').alignItems(VerticalAlign.Center)
       Text($r('app.string.admin_log_desc')).fontSize(13).fontColor('#52665D')
       }.width('100%').alignItems(HorizontalAlign.Start).padding(12).backgroundColor('#F1F5F3').borderRadius(10)
         .enabled(!!this.systemSettings && !this.busy && !this.savingSystem)
         .bindMenu(this.logLevelMenu())
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14).backgroundColor('#FFFFFF').borderRadius(12)

    Column({ space: 8 }) {
      Text($r('app.string.admin_jukebox')).fontWeight(FontWeight.Bold)
      Text($r('app.string.admin_jukebox_desc')).fontColor('#52665D')
      if (!this.jukeboxBusy && !this.jukeboxFailed && this.jukeboxes.length === 0) {
        Text($r('app.string.admin_jukebox_empty')).fontColor('#52665D')
      }
      if (this.systemSettings &&
        (this.jukeboxes.length > 0 || this.systemSettings.subsonic?.jukebox_id)) {
        Select(this.jukeboxOptions()).selected(this.selectedJukeboxIndex())
          .value(this.selectedJukeboxIndex() < 0 ? $r('app.string.admin_jukebox_unavailable') :
            this.jukeboxOptions()[this.selectedJukeboxIndex()].value)
          .accessibilityText($r('app.string.admin_jukebox')).enabled(!this.savingSystem && !this.jukeboxBusy && !this.jukeboxFailed)
          .onSelect((index: number) => { this.saveJukebox(index); })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14).backgroundColor('#FFFFFF').borderRadius(12)

    Column({ space: 8 }) {
      Text($r('app.string.admin_token')).fontWeight(FontWeight.Bold)
      Text($r('app.string.admin_token_desc')).fontColor('#52665D')
      if (this.systemSettings?.plugins?.github_token_error) {
        Text($r('app.string.admin_token_broken')).fontColor('#805600')
      } else if (this.systemSettings) {
        Text(this.systemSettings.plugins?.github_token_set ? $r('app.string.admin_configured') :
          $r('app.string.admin_not_configured')).fontColor('#52665D')
      }
      if (this.systemSettings && this.serverAddress.startsWith('https://')) {
        TextInput({ text: this.tokenDraft, placeholder: $r('app.string.admin_token_placeholder') })
          .type(InputType.Password).showPasswordIcon(false).enableAutoFill(false).copyOption(CopyOptions.None)
          .accessibilityText($r('app.string.admin_token')).enabled(!this.savingSystem && !this.confirmTokenClear)
          .onChange((draft: string) => { this.tokenDraft = draft; })
        if (this.tokenDraft) {
          Button($r('app.string.settings_apply')).enabled(!this.savingSystem && this.tokenDraft.trim().length > 0)
            .onClick(() => { this.saveSystem({ plugins: { github_token: this.tokenDraft.trim() } }); })
        }
      } else if (!this.serverAddress.startsWith('https://')) {
        Text($r('app.string.admin_token_https')).fontColor('#805600')
      }
      if (!this.tokenDraft && (this.systemSettings?.plugins?.github_token_set ||
        this.systemSettings?.plugins?.github_token_error)) {
        if (this.confirmTokenClear) {
          Text($r('app.string.admin_token_clear_confirm')).fontColor('#14251F')
          Row({ space: 8 }) {
            Button($r('app.string.cancel')).onClick(() => { this.confirmTokenClear = false; })
            Button($r('app.string.admin_token_clear')).enabled(!this.savingSystem)
              .onClick(() => { this.saveSystem({ plugins: { github_token_clear: true } }); })
          }
        } else {
          Button($r('app.string.admin_token_clear')).enabled(!this.savingSystem)
            .onClick(() => { this.confirmTokenClear = true; })
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14).backgroundColor('#FFFFFF').borderRadius(12)
  }

  @Builder
  private sourceCard(musicbrainz: boolean) {
    Column({ space: 8 }) {
      Text(musicbrainz ? $r('app.string.admin_musicbrainz') : $r('app.string.admin_netease'))
        .fontWeight(FontWeight.Bold)
      Row({ space: 8 }) {
        Text($r('app.string.admin_enabled')).layoutWeight(1).fontWeight(FontWeight.Medium)
        Toggle({ type: ToggleType.Switch, isOn: musicbrainz ? this.mbEnabled : this.neEnabled })
          .accessibilityText($r('app.string.admin_enabled')).enabled(!this.savingSettings)
          .onChange((next: boolean) => { if (musicbrainz) { this.mbEnabled = next; } else { this.neEnabled = next; } })
      }.width('100%').padding(12).backgroundColor('#F1F5F3').borderRadius(10)
      if (musicbrainz) {
        Text($r('app.string.admin_source_url')).fontColor('#52665D')
        if (this.sourceSettings?.musicbrainz?.api_url === undefined) {
          Text($r('app.string.admin_url_hidden')).fontSize(13).fontColor('#805600')
        }
        TextInput({ text: this.mbUrl, placeholder: 'https://musicbrainz.org/ws/2' })
          .accessibilityText($r('app.string.admin_source_url')).enableAutoFill(false).enabled(!this.savingSettings)
          .onChange((next: string) => { this.mbUrl = next; })
      } else {
        Text(this.sourceSettings?.netease?.cookie_error ? $r('app.string.admin_cookie_unreadable') :
          this.sourceSettings?.netease?.cookie_set ? $r('app.string.admin_cookie_configured') :
          $r('app.string.admin_cookie_missing')).fontSize(13).fontColor('#52665D')
      }
      Text(musicbrainz ? $r('app.string.admin_mb_rate') : $r('app.string.admin_ne_rate')).fontColor('#52665D')
      TextInput({ text: musicbrainz ? this.mbRate : this.neRate, placeholder: $r('app.string.admin_server_default') })
        .type(InputType.Number).enabled(!this.savingSettings)
        .accessibilityText(musicbrainz ? $r('app.string.admin_mb_rate') : $r('app.string.admin_ne_rate'))
        .onChange((next: string) => { if (musicbrainz) { this.mbRate = next; } else { this.neRate = next; } })
      if (this.sourceDirty(musicbrainz)) {
        if (!this.validSource(musicbrainz)) {
          Text($r('app.string.admin_source_invalid')).fontSize(13).fontColor('#A42121')
        }
        Row({ space: 8 }) {
          Button($r('app.string.settings_apply')).enabled(!this.savingSettings && this.validSource(musicbrainz))
            .onClick(() => { this.saveSource(musicbrainz); })
          Button($r('app.string.cancel')).enabled(!this.savingSettings).onClick(() => {
            const settings = this.sourceSettings;
            if (settings) { this.acceptSource(settings, musicbrainz, !musicbrainz); }
          })
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14).backgroundColor('#FFFFFF').borderRadius(12)
  }

  private proxyDraft(github: boolean): string {
    return github ? this.githubUrlDraft : this.globalUrlDraft;
  }

  private proxyDirty(github: boolean): boolean {
    return this.proxyDraft(github) !== (github ? this.networkSettings?.githubUrl : this.networkSettings?.globalUrl);
  }

  @Builder
  private proxyCard(github: boolean) {
    Column({ space: 8 }) {
      Text(github ? $r('app.string.admin_github_proxy') : $r('app.string.admin_global_proxy'))
        .fontWeight(FontWeight.Bold)
      if (github) {
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Text($r('app.string.admin_use_global_proxy')).layoutWeight(1).fontWeight(FontWeight.Medium)
            Toggle({ type: ToggleType.Switch,
              isOn: this.networkSettings?.globalConfigured === true && this.networkSettings?.useGlobal === true })
              .hitTestBehavior(HitTestMode.None).accessibilityLevel('no')
          }.width('100%')
          if (!this.networkSettings?.globalConfigured) {
            Text($r('app.string.admin_proxy_needs_global')).fontSize(13).fontColor('#52665D')
          }
        }.width('100%').alignItems(HorizontalAlign.Start).padding(12).backgroundColor('#F1F5F3').borderRadius(10)
          .accessibilityText($r('app.string.admin_use_global_proxy'))
          .accessibilitySelected(this.networkSettings?.globalConfigured === true && this.networkSettings?.useGlobal === true)
          .enabled(!this.savingSettings && this.networkSettings?.globalConfigured === true)
          .onClick(() => {
            if (this.networkSettings?.globalConfigured) {
              this.saveSettings(5, undefined, { github: { use_global: !this.networkSettings.useGlobal } });
            }
          })
      }
      if (!github || !this.networkSettings?.globalConfigured || !this.networkSettings?.useGlobal) {
        if (github ? this.networkSettings?.githubConfigured && !this.networkSettings?.githubUrl :
          this.networkSettings?.globalConfigured && !this.networkSettings?.globalUrl) {
          Text($r('app.string.admin_url_hidden')).fontSize(13).fontColor('#805600')
        }
        TextInput({ text: this.proxyDraft(github), placeholder: $r('app.string.admin_proxy_placeholder') })
          .accessibilityText(github ? $r('app.string.admin_github_proxy') : $r('app.string.admin_global_proxy'))
          .enableAutoFill(false).enabled(!this.savingSettings)
          .onChange((next: string) => { if (github) { this.githubUrlDraft = next; } else { this.globalUrlDraft = next; } })
        if (this.proxyDirty(github)) {
          if (!isSonicoreAdminPublicUrl(this.proxyDraft(github), true)) {
            Text($r('app.string.admin_proxy_invalid')).fontSize(13).fontColor('#A42121')
          }
          Row({ space: 8 }) {
            Button($r('app.string.settings_apply'))
              .enabled(!this.savingSettings && isSonicoreAdminPublicUrl(this.proxyDraft(github), true))
              .onClick(() => {
                const draft = this.proxyDraft(github);
                const update: SonicoreAdminNetworkUpdate = github ? { github: { proxy_url: draft } } : { proxy_url: draft };
                this.saveSettings(5, undefined, update);
              })
            Button($r('app.string.cancel')).enabled(!this.savingSettings).onClick(() => {
              const settings = this.networkSettings;
              if (settings) { this.acceptNetwork(settings, !github, github); }
            })
          }
        }
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14).backgroundColor('#FFFFFF').borderRadius(12)
  }

  @Builder
  private libraryMenu(library: SonicoreAdminLibrary) {
    Menu() {
      if (library.can_scan) {
        MenuItem({ content: $r('app.string.admin_library_scan'), startIcon: $r('app.media.player_queue_refresh') })
          .enabled(this.canScanLibrary(library))
          .onClick(() => { this.showLibraryAction('scan', library); })
      }
      if (this.canDeleteLibrary(library)) {
        MenuItem({ content: $r('app.string.admin_library_delete'), startIcon: $r('app.media.selection_delete') })
          .onClick(() => { this.showLibraryAction('delete', library); })
      }
    }
  }

  @Builder
  private libraryCard(card: SonicoreAdminLibraryCard) {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(card.library.name).fontSize(16).fontWeight(FontWeight.Bold).fontColor('#14251F')
          .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (card.library.last_scan_errors > 0) {
          Text(sonicoreString($r('app.string.admin_library_scan_errors'), card.library.last_scan_errors))
            .fontSize(12).fontColor('#805600')
        }
      }.width('100%')
      Text(sonicoreString($r('app.string.admin_track_count'), card.library.track_count)).fontColor('#52665D').fontSize(13)
      if (card.scan?.status === 'running') {
        Text(sonicoreString($r('app.string.admin_library_progress'), card.scan?.scanned ?? 0,
          (card.scan?.total_files ?? 0) > 0 ? `${card.scan?.total_files ?? 0}` : '?')).fontColor('#13654C').fontSize(13)
        if ((card.scan?.total_files ?? 0) > 0) {
          Progress({ value: card.scan?.scanned ?? 0, total: card.scan?.total_files ?? 100, type: ProgressType.Linear })
            .width('100%').color('#16845F')
        }
        if ((card.scan?.errors ?? 0) > 0) {
          Text(sonicoreString($r('app.string.admin_library_scan_errors'), card.scan?.errors ?? 0))
            .fontSize(12).fontColor('#805600')
        }
      }
      if (card.statusUnavailable || card.scan?.status === 'failed' || card.scan?.status === 'cancelled') {
        Text(card.statusUnavailable ? $r('app.string.admin_library_status_unavailable') :
          card.scan?.status === 'cancelled' ? $r('app.string.admin_library_scan_cancelled') :
          $r('app.string.admin_library_scan_failed')).fontSize(13).fontColor('#A42121')
      }
      if (card.library.path) {
        Text(card.library.path).fontSize(13).fontColor('#52665D').copyOption(CopyOptions.None)
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14).backgroundColor('#FFFFFF').borderRadius(12)
      .onClick(() => {
        if (!this.librarySaving && !this.busy && (card.library.can_scan || this.canDeleteLibrary(card.library))) {
          this.libraryMenuId = card.library.id;
        }
      })
      .bindMenu(this.libraryMenuId === card.library.id, this.libraryMenu(card.library), {
        onDisappear: () => { if (this.libraryMenuId === card.library.id) { this.libraryMenuId = ''; } }
      })
  }

  @Builder
  private libraryDirectorySheet() {
    Column({ space: 12 }) {
      Text($r('app.string.admin_library_directory_title')).fontSize(20).fontWeight(FontWeight.Bold)
      Row({ space: 8 }) {
        TextInput({ text: this.libraryDirectoryDraft, placeholder: $r('app.string.admin_library_path') })
          .layoutWeight(1).accessibilityText($r('app.string.admin_library_path')).enableAutoFill(false)
          .enabled(!this.libraryDirectoryBusy)
          .onChange((draft: string) => { this.libraryDirectoryDraft = draft; })
        Button($r('app.string.admin_library_browse')).enabled(!this.libraryDirectoryBusy)
          .onClick(() => { this.browseLibraryDirectories(this.libraryDirectoryDraft); })
      }.width('100%')
      Scroll() {
        Column({ space: 6 }) {
          if (this.libraryDirectoryBusy) {
            SonicoreListSpinner()
          } else if (this.libraryDirectoryError) {
            Text(this.libraryDirectoryError).fontColor('#A42121')
          } else if (this.libraryDirectories) {
            if (this.libraryDirectories.has_parent) {
              Button($r('app.string.admin_library_parent')).width('100%')
                .backgroundColor('#E9F0EC').fontColor('#13654C').onClick(() => { this.browseLibraryParent(); })
            }
            ForEach(this.libraryDirectories.dirs ?? [], (directory: SonicoreAdminDirectory) => {
              Button(directory.name).width('100%').backgroundColor('#E9F0EC').fontColor('#13654C')
                .onClick(() => { this.browseLibraryDirectories(directory.path); })
            }, (directory: SonicoreAdminDirectory): string => directory.path)
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
      Row({ space: 8 }) {
        Button($r('app.string.close')).layoutWeight(1).onClick(() => { this.closeLibraryBrowser(); })
        Button($r('app.string.admin_library_use_path')).layoutWeight(1).backgroundColor('#16845F')
          .enabled(!this.libraryDirectoryBusy && !!this.libraryDirectoryDraft.trim())
          .onClick(() => {
            this.libraryPathDraft = this.libraryDirectoryDraft.trim();
            this.closeLibraryBrowser();
          })
      }.width('100%')
    }.width('100%').height('100%').padding(24).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private libraryForm() {
    Column({ space: 8 }) {
      Text($r('app.string.admin_library_add')).fontWeight(FontWeight.Bold)
      Row({ space: 8 }) {
        TextInput({ text: this.libraryNameDraft, placeholder: $r('app.string.admin_library_name') })
          .layoutWeight(1).accessibilityText($r('app.string.admin_library_name')).enabled(!this.librarySaving)
          .onChange((draft: string) => { this.libraryNameDraft = draft; })
        Button($r('app.string.admin_library_folder')).enabled(!this.librarySaving)
          .onClick(() => {
            this.libraryBrowsing = true;
            this.browseLibraryDirectories(this.libraryPathDraft);
          })
          .bindSheet($$this.libraryBrowsing, this.libraryDirectorySheet(), {
            preferType: SheetType.BOTTOM, height: '75%', showClose: false,
            onWillDisappear: () => { this.closeLibraryBrowser(); }
          })
      }.width('100%')
      Text(this.libraryPathDraft).fontSize(13).fontColor('#52665D')
      if (this.libraryCreateError) { Text(this.libraryCreateError).fontColor('#A42121') }
      Row({ space: 8 }) {
        Button($r('app.string.admin_library_create'))
          .enabled(!this.librarySaving && !this.busy && !!this.libraryNameDraft.trim() && !!this.libraryPathDraft.trim())
          .onClick(() => { this.mutateLibrary('create'); })
        Button($r('app.string.cancel')).enabled(!this.librarySaving).onClick(() => { this.resetLibraryForm(); })
      }
    }.width('100%').alignItems(HorizontalAlign.Start).padding(14).backgroundColor('#FFFFFF').borderRadius(12)
  }

  @Builder
  private libraryPanel() {
    if (this.busy && this.libraryCards.length === 0 && !this.libraryAdding) { SonicoreListSpinner() }
    ForEach(this.libraryCards, (card: SonicoreAdminLibraryCard) => {
      this.libraryCard(card)
    }, (card: SonicoreAdminLibraryCard): string => `${card.library.id}:${JSON.stringify(card)}`)
    if (this.libraryAdding) {
      this.libraryForm()
    } else {
      Button($r('app.string.admin_library_add')).width('100%').height(60).borderRadius(12)
        .backgroundColor('#FFFFFF').fontColor('#13654C').border({ width: 1, color: '#A9C7B9', style: BorderStyle.Dashed })
        .enabled(!this.librarySaving).onClick(() => {
          this.resetLibraryForm();
          this.libraryAdding = true;
        })
    }
  }

  @Builder
  private libraryActionDialog() {
    Stack() {
    Column({ space: 12 }) {
      Text(this.libraryActionKind === 'scan' ? $r('app.string.admin_library_scan') : $r('app.string.admin_library_delete'))
        .fontSize(20).fontWeight(FontWeight.Bold)
      Text(this.libraryTarget?.name ?? '').fontColor('#52665D')
      if (this.libraryActionKind === 'scan') {
        Row({ space: 8 }) {
          this.libraryScanOption($r('app.string.admin_library_scan_missing'), 'missing')
          this.libraryScanOption($r('app.string.admin_library_scan_overwrite'), 'overwrite')
        }.width('100%')
        Text(this.libraryScanMode === 'missing' ? $r('app.string.admin_library_scan_missing_desc') :
          $r('app.string.admin_library_scan_overwrite_desc')).fontSize(13).fontColor('#52665D')
      } else {
        Text($r('app.string.admin_library_delete_confirm')).fontColor('#52665D')
      }
      if (this.libraryActionError) { Text(this.libraryActionError).fontColor('#A42121') }
      Row({ space: 8 }) {
        Button($r('app.string.cancel')).enabled(!this.librarySaving).onClick(() => {
          this.libraryActionError = '';
          this.libraryActionShown = false;
        })
        Button(this.libraryActionKind === 'scan' ? $r('app.string.admin_library_scan') : $r('app.string.admin_library_delete'))
          .backgroundColor(this.libraryActionKind === 'scan' ? '#16845F' : '#A42121')
          .enabled(!this.librarySaving && !this.busy && this.libraryActionAvailable())
          .onClick(() => { this.mutateLibrary(this.libraryActionKind); })
        if (this.librarySaving) { LoadingProgress().width(18).height(18).color('#16845F') }
      }
    }.width('calc(100% - 40vp)').constraintSize({ maxWidth: 440 }).padding(20)
      .alignItems(HorizontalAlign.Start).backgroundColor(Color.White).borderRadius(20)
    }.width('100%').height('100%').backgroundColor('#66000000')
  }

  @Builder
  private libraryScanOption(label: Resource, mode: SonicoreAdminScanMode) {
    Button(label).layoutWeight(1).height(44).padding(4)
      .backgroundColor(this.libraryScanMode === mode ? '#D1E8DD' : '#F1F5F3').fontColor('#13654C')
      .accessibilitySelected(this.libraryScanMode === mode).enabled(!this.librarySaving)
      .onClick(() => { this.libraryScanMode = mode; })
  }

  @Builder
  private tabPanel(tab: number) {
    if (this.selectedTab === tab) {
      Stack({ alignContent: Alignment.Top }) {
      Scroll() {
        Column({ space: 12 }) {
          if (this.blocked) {
            Row()
          } else if (tab === 1) {
            this.libraryPanel()
          } else if (tab === 0 && (this.systemSettings || this.warnings.length || this.jukeboxes.length)) {
            this.systemPanel()
          } else if (tab === 3 && this.sourceSettings) {
            this.sourceCard(true)
            this.sourceCard(false)
          } else if (tab === 5 && this.networkSettings) {
            this.proxyCard(false)
            this.proxyCard(true)
          } else if ((tab === 3 || tab === 5) && !this.serverAddress.startsWith('https://')) {
            Column({ space: 8 }) {
              Text(tab === 3 ? $r('app.string.admin_sources') : $r('app.string.admin_network')).fontWeight(FontWeight.Bold)
              Text($r('app.string.admin_network_https')).fontColor('#52665D')
            }.width('100%').alignItems(HorizontalAlign.Start).padding(14).backgroundColor('#FFFFFF').borderRadius(12)
          } else if (this.isLoading() && this.entries.length === 0) {
            SonicoreListSpinner()
          } else if (tab === 0) {
            this.systemPanel()
          } else if (this.entries.length === 0) {
            if (!this.failure) { Text($r('app.string.admin_empty')).fontColor('#52665D') }
          } else {
            ForEach(this.entries, (entry: SonicoreAdminItem) => {
              Column({ space: 4 }) {
                Text(entry.label).fontColor('#14251F').fontWeight(FontWeight.Medium)
                Text(entry.detail).fontColor('#52665D').copyOption(CopyOptions.None)
              }.width('100%').alignItems(HorizontalAlign.Start).padding(14).backgroundColor('#FFFFFF').borderRadius(12)
            }, (entry: SonicoreAdminItem, index: number): string => `${entry.label}\n${entry.detail}\n${index}`)
          }
        }.width('100%').constraintSize({ maxWidth: 720 }).alignItems(HorizontalAlign.Start).padding(16)
      }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Auto)
      if (!this.errorDismissed && this.errorMessage()) {
        Row({ space: 8 }) {
          Text(this.errorMessage()).layoutWeight(1).fontColor('#A42121').maxLines(4)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Button() {
            Image($r('app.media.selection_close')).width(20).height(20).draggable(false)
          }.width(40).height(40).padding(0).backgroundColor(Color.Transparent)
            .accessibilityText($r('app.string.close')).onClick(() => { this.errorDismissed = true; })
        }.width('calc(100% - 32vp)').margin({ top: 6 }).padding({ left: 12, right: 4 })
          .backgroundColor('#FFF0ED').borderRadius(10).shadow({ radius: 8, color: '#2014251F', offsetY: 2 })
      }
      }.width('100%').height('100%')
    }
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Button() {
          Image($r('app.media.mine_back')).width(24).height(24).draggable(false)
        }.width(44).height(44).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText($r('app.string.back')).onClick(() => { this.onBack(); })
        Row({ space: 8 }) {
          Text($r('app.string.admin_management')).fontSize(20).fontWeight(FontWeight.Bold).fontColor('#14251F')
          if (this.isLoading()) {
            LoadingProgress().width(18).height(18).color('#16845F')
              .accessibilityText($r('app.string.loading'))
          }
        }.layoutWeight(1)
        Button() {
          Image($r('app.media.player_queue_refresh')).width(22).height(22).draggable(false)
        }.width(44).height(44).padding(0).backgroundColor(Color.Transparent)
          .accessibilityText($r('app.string.admin_refresh')).enabled(!this.busy && !this.savingSystem && !this.savingSettings && !this.librarySaving && !this.blocked &&
            (this.selectedTab !== 0 || (!this.warningsBusy && !this.jukeboxBusy)))
          .onClick(() => { this.load(this.selectedTab); })
      }.width('100%').padding({ left: 12, right: 12 }).margin({ top: 10 })
        Tabs({ barPosition: BarPosition.Start }) {
          TabContent() { this.tabPanel(0) }.tabBar(this.systemTabLabel)
          TabContent() { this.tabPanel(1) }.tabBar(this.adminTabLabel($r('app.string.admin_libraries'), 1))
          TabContent() { this.tabPanel(2) }.tabBar(this.adminTabLabel($r('app.string.admin_devices'), 2))
          TabContent() { this.tabPanel(3) }.tabBar(this.adminTabLabel($r('app.string.admin_sources'), 3))
          TabContent() { this.tabPanel(4) }.tabBar(this.adminTabLabel($r('app.string.admin_notifications'), 4))
          TabContent() { this.tabPanel(5) }.tabBar(this.adminTabLabel($r('app.string.admin_network'), 5))
          TabContent() { this.tabPanel(6) }.tabBar(this.adminTabLabel($r('app.string.admin_users'), 6))
        }.barMode(BarMode.Scrollable).barHeight(40).width('100%').layoutWeight(1)
          .onChange((index: number) => { if (index !== this.selectedTab) { this.load(index); } })
    }.width('100%').height('100%').backgroundColor('#E9F0EC')
      .bindContentCover($$this.libraryActionShown, this.libraryActionDialog(), {
        modalTransition: ModalTransition.ALPHA, backgroundColor: Color.Transparent
      })
  }
}
