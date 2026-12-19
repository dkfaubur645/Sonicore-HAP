import { common } from '@kit.AbilityKit';
import { normalizeSonicoreUrl, SonicoreClient, SonicoreSession } from '../server/SonicoreClient';
import { SonicoreAccount, SonicoreServerProfile, SonicoreServerStore } from '../server/SonicoreServerStore';
import { getAccountSession, refreshSession, rememberSession, selectSonicoreAccount, signOut } from '../server/SonicoreSessions';
import { sonicoreString } from '../SonicoreStrings';
import { SonicoreSongs } from './SonicoreSongs';
import { SonicoreServerAdmin } from './SonicoreServerAdmin';

const INK: string = '#14251F';
const MUTED: string = '#52665D';
const GREEN: string = '#13654C';
const FIELD: string = '#EDF3F0';
const PAPER: string = '#FFFFFF';

class SonicoreAdminRoute {
  address: string;
  account: string;

  constructor(address: string, account: string) {
    this.address = address;
    this.account = account;
  }
}

enum SonicoreScreen {
  Loading,
  StorageError,
  Address,
  Login,
  Servers,
  ServerDetails
}

@Entry
@Component
struct Index {
  @State private screen: SonicoreScreen = SonicoreScreen.Loading;
  @State private profiles: SonicoreServerProfile[] = [];
  @State private addressInput: string = '';
  @State private loginAddress: string = '';
  @State private usernameInput: string = '';
  @State private passwordInput: string = '';
  @State private removalAddress: string = '';
  @State private settingsAddress: string = '';
  @State private settingsAccounts: SonicoreAccount[] = [];
  @State private settingsCurrent: string = '';
  @State private removalAccount: string = '';
  @State private removalUsername: string = '';
  private loginFromSettings: boolean = false;
  @State private busy: boolean = false;
  @State private message: string = '';
  @State private notice: string = '';
  @State private activeAddress: string = '';
  @State private activeAccount: string = '';
  private stopHome: () => void = () => {};
  private libraryStack: NavPathStack = new NavPathStack();
  private handleHomeBack: () => boolean = () => false;
  private lastExitBack: number = 0;

  onPageHide(): void {
    this.lastExitBack = 0;
  }

  aboutToAppear(): void {
    this.loadServers();
  }

  onBackPress(): boolean {
    const previousBack = this.lastExitBack;
    this.lastExitBack = 0;
    if (this.libraryStack.size() > 0) {
      return false;
    }
    if (this.busy || this.screen === SonicoreScreen.Loading) {
      return true;
    }
    if (this.removalAccount) { this.removalAccount = ''; return true; }
    if (this.removalAddress) {
      this.removalAddress = '';
      this.message = '';
      return true;
    }
    if (this.screen === SonicoreScreen.Login || this.screen === SonicoreScreen.ServerDetails ||
      (this.screen === SonicoreScreen.Address && this.profiles.length > 0)) {
      this.backToServersOrAddress();
      return true;
    }
    if (this.activeAddress && this.handleHomeBack()) { return true; }
    const now = Date.now();
    if (previousBack > 0 && now - previousBack < 2000) { return false; }
    this.lastExitBack = now;
    this.getUIContext().getPromptAction().showToast({ message: $r('app.string.press_back_to_exit'), duration: 2000 });
    return true;
  }

  private async loadServers(): Promise<void> {
    this.screen = SonicoreScreen.Loading;
    this.message = '';
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    if (context) {
      try {
        this.profiles = await SonicoreServerStore.load(context);
        for (const profile of this.profiles) {
          try {
            if (profile.current && (getAccountSession(profile.address, profile.current) ||
              await refreshSession(profile.address, profile.current))) {
              this.openSongs(profile.address, profile.current);
              return;
            }
          } catch (_) {
            this.notice = sonicoreString($r('app.string.err_restore_retry'));
          }
        }
        this.screen = this.profiles.length ? SonicoreScreen.Servers : SonicoreScreen.Address;
        return;
      } catch (_) {
        this.message = sonicoreString($r('app.string.err_saved_servers'));
      }
    } else {
      this.message = sonicoreString($r('app.string.err_app_data'));
    }
    this.screen = SonicoreScreen.StorageError;
  }

  private addServer(): void {
    this.loginFromSettings = false;
    this.addressInput = '';
    this.usernameInput = '';
    this.passwordInput = '';
    this.message = '';
    this.notice = '';
    this.screen = SonicoreScreen.Address;
  }

  private backToServersOrAddress(): void {
    this.message = '';
    this.passwordInput = '';
    if (this.screen === SonicoreScreen.Login && this.loginFromSettings) {
      this.loginFromSettings = false;
      this.screen = SonicoreScreen.ServerDetails;
      return;
    }
    this.screen = this.profiles.length > 0 ? SonicoreScreen.Servers : SonicoreScreen.Address;
  }

  private showServerDetails(profile: SonicoreServerProfile): void {
    this.settingsAddress = profile.address;
    this.settingsAccounts = profile.accounts;
    this.settingsCurrent = profile.current;
    this.removalAccount = '';
    this.message = '';
    this.notice = '';
    this.screen = SonicoreScreen.ServerDetails;
  }

  private startSettingsLogin(): void {
    this.loginFromSettings = true;
    this.loginAddress = this.settingsAddress;
    this.usernameInput = '';
    this.passwordInput = '';
    this.message = '';
    this.notice = '';
    this.screen = SonicoreScreen.Login;
  }

  private async removeLoginUser(): Promise<void> {
    const id = this.removalAccount;
    if (this.busy || !id || id === this.settingsCurrent) { return; }
    const address: string = this.settingsAddress;
    this.busy = true;
    this.message = '';
    this.notice = '';
    try {
      const context: common.Context | undefined = this.getUIContext().getHostContext();
      if (!context) {
        throw new Error(sonicoreString($r('app.string.err_app_data')));
      }
      await signOut(address, true, id);
      const accounts = this.settingsAccounts.filter((account: SonicoreAccount): boolean => account.id !== id);
      const updated: SonicoreServerProfile[] = this.profiles.map<SonicoreServerProfile>(
        (profile: SonicoreServerProfile): SonicoreServerProfile =>
          profile.address === address ? { address: address, accounts: accounts, current: profile.current } : profile);
      try {
        await SonicoreServerStore.save(context, updated);
        this.profiles = updated;
        this.settingsAccounts = accounts;
        this.removalAccount = '';
      } catch (_) {
        this.message = sonicoreString($r('app.string.server_manage_save_error'));
      }
    } catch (_) {
      this.message = sonicoreString($r('app.string.err_sign_out'));
    } finally {
      this.busy = false;
    }
  }

  private async connect(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.message = '';
    try {
      const address: string = normalizeSonicoreUrl(this.addressInput);
      await SonicoreClient.checkServer(address);
      const saved: SonicoreServerProfile | undefined = this.profiles.find((profile: SonicoreServerProfile) =>
        profile.address === address);
      const account = saved?.accounts.find((item: SonicoreAccount): boolean => item.id === saved?.current);
      await this.restoreAccount(address, account?.id ?? '', account?.username ?? '', false);
    } catch (error) {
      this.message = error instanceof Error ? error.message : sonicoreString($r('app.string.err_connect'));
    } finally {
      this.busy = false;
    }
  }

  private async openServer(profile: SonicoreServerProfile): Promise<void> {
    if (this.busy) { return; }
    this.busy = true;
    try {
      const account = profile.accounts.find((item: SonicoreAccount): boolean => item.id === profile.current);
      await this.restoreAccount(profile.address, profile.current, account?.username ?? '', false);
    } finally {
      this.busy = false;
    }
  }

  private async switchAccount(account: SonicoreAccount): Promise<void> {
    if (this.busy || this.removalAccount) { return; }
    this.busy = true;
    try {
      await this.restoreAccount(this.settingsAddress, account.id, account.username, true);
    } finally {
      this.busy = false;
    }
  }

  private async restoreAccount(address: string, id: string, username: string, fromSettings: boolean): Promise<void> {
    this.loginFromSettings = fromSettings;
    this.message = '';
    this.notice = '';
    this.addressInput = address;
    this.loginAddress = address;
    this.usernameInput = username;
    this.passwordInput = '';
    try {
      if (id && (getAccountSession(address, id) || await refreshSession(address, id))) {
        const profile = this.profiles.find((item: SonicoreServerProfile): boolean => item.address === address);
        if (profile && (profile.current !== id || this.profiles[0]?.address !== address)) {
          await this.saveProfile({ address: address, accounts: profile.accounts, current: id });
        }
        this.openSongs(address, id);
        return;
      }
    } catch (error) {
      this.message = error instanceof Error ? error.message : sonicoreString($r('app.string.err_restore_retry'));
      if (getAccountSession(address, id) && fromSettings) { return; }
    }
    this.screen = SonicoreScreen.Login;
  }

  private async saveProfile(profile: SonicoreServerProfile): Promise<void> {
    const context = this.getUIContext().getHostContext();
    if (!context) { throw new Error(sonicoreString($r('app.string.err_app_data'))); }
    const updated = this.profiles.filter((item: SonicoreServerProfile): boolean => item.address !== profile.address);
    updated.unshift(profile);
    await SonicoreServerStore.save(context, updated);
    this.profiles = updated;
  }

  private closeSongs(): void {
    if (!this.activeAddress) { return; }
    this.stopHome();
    selectSonicoreAccount(this.activeAddress, '');
    this.activeAddress = '';
    this.activeAccount = '';
    this.libraryStack.clear(false);
  }

  private openSongs(address: string, id: string): void {
    this.screen = SonicoreScreen.Servers;
    if (this.activeAddress !== address || this.activeAccount !== id) {
      this.closeSongs();
      selectSonicoreAccount(address, id);
      this.activeAccount = id;
      this.activeAddress = address;
    }
    this.libraryStack.clear(false);
  }

  private async removeServer(): Promise<void> {
    const address: string = this.removalAddress;
    if (this.busy || !address) {
      return;
    }
    this.busy = true;
    this.message = '';
    this.notice = '';
    try {
      const context: common.Context | undefined = this.getUIContext().getHostContext();
      if (!context) {
        throw new Error(sonicoreString($r('app.string.err_app_data')));
      }
      const remaining: SonicoreServerProfile[] = this.profiles.filter((profile: SonicoreServerProfile) =>
        profile.address !== address);
      const profile = this.profiles.find((item: SonicoreServerProfile): boolean => item.address === address);
      if (this.activeAddress === address) { this.closeSongs(); }
      for (const account of profile?.accounts ?? []) { await signOut(address, false, account.id); }
      await SonicoreServerStore.save(context, remaining);
      this.profiles = remaining;
      this.removalAddress = '';
      if (remaining.length === 0) {
        this.addServer();
      }
    } catch (_) {
      this.message = sonicoreString($r('app.string.err_remove_server'));
    } finally {
      this.busy = false;
    }
  }

  private async login(): Promise<void> {
    if (this.busy) {
      return;
    }
    const username: string = this.usernameInput.trim();
    if (!username || !this.passwordInput) {
      this.message = sonicoreString($r('app.string.enter_credentials'));
      return;
    }
    this.busy = true;
    this.message = '';
    const address: string = this.loginAddress;
    try {
      const auth: SonicoreSession = await SonicoreClient.signIn(address, username, this.passwordInput);
      this.passwordInput = '';
      const profile = this.profiles.find((item: SonicoreServerProfile): boolean => item.address === address);
      const accounts = profile?.accounts ?? [];
      const id = `user:${auth.user_id}`;
      const updated = accounts.filter((item: SonicoreAccount): boolean => item.id !== id);
      updated.push({ id: id, username: auth.username });
      try {
        await rememberSession(address, id, auth);
      } catch (_) {
        this.notice = sonicoreString($r('app.string.err_save_credentials'));
      }
      await this.saveProfile({ address: address, accounts: updated, current: id });
      this.loginFromSettings = false;
      this.openSongs(address, id);
    } catch (error) {
      this.passwordInput = '';
      this.message = error instanceof Error ? error.message : sonicoreString($r('app.string.err_login'));
    } finally {
      this.busy = false;
    }
  }

  @Builder
  private addressForm() {
    Column({ space: 14 }) {
      Text($r('app.string.connect_server')).fontSize(25).fontWeight(FontWeight.Bold).fontColor(INK)
      Text($r('app.string.connect_hint')).fontSize(15).fontColor(MUTED)
      Text($r('app.string.server_address')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK)
      TextInput({ text: this.addressInput, placeholder: 'https://music.example.com' })
        .id('serverAddress')
        .accessibilityText($r('app.string.server_address'))
        .width('100%').height(50).backgroundColor(FIELD).fontColor(INK).placeholderColor(MUTED)
        .enabled(!this.busy)
        .onChange((input: string) => { this.addressInput = input; this.message = ''; })
        .onSubmit(() => { this.connect(); })
      Button(this.busy ? $r('app.string.connecting') : $r('app.string.connect_server'))
        .id('connectServer')
        .width('100%').height(48).backgroundColor(GREEN).enabled(!this.busy)
        .onClick(() => { this.connect(); })
      Button($r('app.string.back_servers')).width('100%').height(44).backgroundColor(FIELD).fontColor(GREEN)
        .enabled(!this.busy).visibility(this.profiles.length > 0 ? Visibility.Visible : Visibility.None)
        .onClick(() => { this.backToServersOrAddress(); })
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(20).backgroundColor(PAPER).borderRadius(20)
    .visibility(this.screen === SonicoreScreen.Address ? Visibility.Visible : Visibility.None)
  }

  @Builder
  private loginForm() {
    Column({ space: 14 }) {
      Text($r('app.string.login_sonicore')).fontSize(25).fontWeight(FontWeight.Bold).fontColor(INK)
      Text(this.loginAddress).fontSize(14).fontColor(MUTED).width('100%')
      Text($r('app.string.http_warning'))
        .fontSize(14).fontColor('#844200').lineHeight(20)
        .visibility(this.loginAddress.startsWith('http://') ? Visibility.Visible : Visibility.None)
      Text($r('app.string.username')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK)
      TextInput({ text: this.usernameInput, placeholder: $r('app.string.enter_username') }).id('loginUsername')
        .accessibilityText($r('app.string.username'))
        .width('100%').height(50).backgroundColor(FIELD).fontColor(INK).placeholderColor(MUTED)
        .enabled(!this.busy)
        .onChange((input: string) => { this.usernameInput = input; this.message = ''; })
      Text($r('app.string.password')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK)
      TextInput({ text: this.passwordInput, placeholder: $r('app.string.enter_password') }).id('loginPassword')
        .accessibilityText($r('app.string.password')).type(InputType.Password).copyOption(CopyOptions.None)
        .width('100%').height(50).backgroundColor(FIELD).fontColor(INK).placeholderColor(MUTED)
        .enabled(!this.busy)
        .onChange((input: string) => { this.passwordInput = input; this.message = ''; })
      Button(this.loginAddress.startsWith('http://') ? $r('app.string.login_http') : $r('app.string.login')).id('signIn')
        .width('100%').height(48).backgroundColor(GREEN).enabled(!this.busy)
        .visibility(this.busy ? Visibility.None : Visibility.Visible)
        .onClick(() => { this.login(); })
      Button($r('app.string.logging_in')).width('100%').height(48).backgroundColor(GREEN).enabled(false)
        .visibility(this.busy ? Visibility.Visible : Visibility.None)
      Button($r('app.string.back')).width('100%').height(44).backgroundColor(FIELD).fontColor(GREEN).enabled(!this.busy)
        .onClick(() => { this.backToServersOrAddress(); })
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(20).backgroundColor(PAPER).borderRadius(20)
    .visibility(this.screen === SonicoreScreen.Login ? Visibility.Visible : Visibility.None)
  }

  @Builder
  private serverList() {
    Column({ space: 14 }) {
      Text($r('app.string.my_servers')).fontSize(25).fontWeight(FontWeight.Bold).fontColor(INK)
      Column({ space: 10 }) {
        Text($r('app.string.remove_question')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(INK)
        Text(this.removalAddress).fontSize(14).fontColor(MUTED)
        Text($r('app.string.remove_hint')).fontSize(14).fontColor(MUTED)
        Row({ space: 10 }) {
          Button($r('app.string.cancel')).backgroundColor(PAPER).fontColor(INK).enabled(!this.busy)
            .onClick(() => { this.removalAddress = ''; this.message = ''; })
          Button(this.busy ? $r('app.string.removing') : $r('app.string.confirm_remove'))
            .backgroundColor('#A42121').enabled(!this.busy)
            .onClick(() => { this.removeServer(); })
        }
      }.width('100%').padding(14).alignItems(HorizontalAlign.Start).borderRadius(12).backgroundColor(FIELD)
      .visibility(this.removalAddress ? Visibility.Visible : Visibility.None)
      ForEach(this.profiles, (profile: SonicoreServerProfile) => {
        Row({ space: 8 }) {
          Button({ type: ButtonType.Normal }) {
            Column({ space: 4 }) {
              Text(profile.address).width('100%').fontSize(15).fontWeight(FontWeight.Medium).fontColor(INK)
              Text(this.currentUsername(profile))
                .width('100%').fontSize(14).fontColor(MUTED)
            }.alignItems(HorizontalAlign.Start).width('100%')
          }
          .layoutWeight(1).padding(8).borderRadius(12).backgroundColor(PAPER)
          .enabled(!this.removalAddress && !this.busy)
           .onClick(() => { this.openServer(profile); })
           Button({ type: ButtonType.Normal }) {
             Image($r('app.media.server_gear')).width(24).height(24).fillColor(GREEN)
           }.width(44).height(44).padding(0).borderRadius(12).backgroundColor(FIELD)
            .accessibilityText($r('app.string.server_manage_title'))
            .enabled(!this.removalAddress && !this.busy)
            .onClick(() => { this.showServerDetails(profile); })
           Button({ type: ButtonType.Normal }) {
             Image($r('app.media.menu_delete')).width(24).height(24).fillColor('#A42121')
           }.width(44).height(44).padding(0).borderRadius(12).backgroundColor(FIELD)
            .accessibilityText($r('app.string.remove'))
            .enabled(!this.removalAddress && !this.busy)
            .onClick(() => { this.removalAddress = profile.address; this.message = ''; this.notice = ''; })
        }
        .width('100%').padding(10).backgroundColor(PAPER).borderRadius(16)
      }, (profile: SonicoreServerProfile): string => `${profile.address}\n${profile.current}`)
      Button($r('app.string.add_server')).id('addServer').width('100%').height(48).backgroundColor(GREEN)
        .enabled(!this.removalAddress && !this.busy)
        .onClick(() => { this.addServer(); })
    }
    .width('100%').alignItems(HorizontalAlign.Start)
    .visibility(this.screen === SonicoreScreen.Servers ? Visibility.Visible : Visibility.None)
  }

  private currentUsername(profile: SonicoreServerProfile): string | Resource {
    return profile.accounts.find((account: SonicoreAccount): boolean => account.id === profile.current)?.username ??
      $r('app.string.server_manage_no_user');
  }

  @Builder
  private serverDetails() {
    Column({ space: 14 }) {
      Text($r('app.string.server_manage_title')).fontSize(25).fontWeight(FontWeight.Bold).fontColor(INK)
      Text(this.settingsAddress).width('100%').fontSize(14).fontColor(MUTED)
      Text($r('app.string.server_manage_login_user')).fontSize(14).fontWeight(FontWeight.Medium).fontColor(INK)
      if (!this.settingsAccounts.length) {
        Text($r('app.string.server_manage_no_user')).fontSize(16).fontColor(MUTED)
      }
      if (this.removalAccount) {
        Column({ space: 10 }) {
          Text($r('app.string.server_manage_remove_user')).fontSize(16).fontWeight(FontWeight.Medium).fontColor(INK)
          Text(this.removalUsername).fontSize(14).fontColor(MUTED)
          Row({ space: 10 }) {
            Button($r('app.string.cancel')).enabled(!this.busy)
              .onClick(() => { this.removalAccount = ''; this.message = ''; })
            Button($r('app.string.confirm_remove')).backgroundColor('#A42121').enabled(!this.busy)
              .onClick(() => { this.removeLoginUser(); })
          }
        }.width('100%').padding(14).alignItems(HorizontalAlign.Start).borderRadius(12).backgroundColor(FIELD)
      }
      ForEach(this.settingsAccounts, (account: SonicoreAccount) => {
        Row({ space: 8 }) {
          Button({ type: ButtonType.Normal }) {
            Column({ space: 4 }) {
              Text(account.username).fontSize(16).fontWeight(FontWeight.Medium).fontColor(INK).width('100%')
              Text(account.id === this.settingsCurrent ? $r('app.string.server_manage_current') :
                $r('app.string.server_manage_switch')).fontSize(13).fontColor(GREEN).width('100%')
            }.alignItems(HorizontalAlign.Start).width('100%')
          }.layoutWeight(1).padding(12).borderRadius(12)
          .backgroundColor(account.id === this.settingsCurrent ? '#CFE9DD' : FIELD)
          .enabled(!this.busy && !this.removalAccount)
          .onClick(() => { this.switchAccount(account); })
          if (account.id !== this.settingsCurrent) {
            Button({ type: ButtonType.Normal }) {
              Image($r('app.media.menu_delete')).width(24).height(24).fillColor('#A42121')
            }.width(44).height(44).padding(0).borderRadius(12).backgroundColor(FIELD)
            .accessibilityText($r('app.string.server_manage_remove_user'))
            .enabled(!this.busy && !this.removalAccount)
            .onClick(() => { this.removalAccount = account.id; this.removalUsername = account.username; this.message = ''; })
          }
        }.width('100%')
      }, (account: SonicoreAccount): string => account.id)
      Button($r('app.string.server_manage_add_user')).width('100%').height(48)
        .backgroundColor(GREEN).enabled(!this.busy && !this.removalAccount)
        .onClick(() => { this.startSettingsLogin(); })
      Button($r('app.string.back_servers')).width('100%').height(44).backgroundColor(FIELD).fontColor(GREEN)
        .enabled(!this.busy && !this.removalAccount).onClick(() => { this.backToServersOrAddress(); })
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(20).backgroundColor(PAPER).borderRadius(20)
    .visibility(this.screen === SonicoreScreen.ServerDetails ? Visibility.Visible : Visibility.None)
  }

  @Builder
  private serverManagement() {
    Scroll() {
      Column({ space: 16 }) {
        Text('SONICORE').fontSize(15).fontWeight(FontWeight.Bold).letterSpacing(3).fontColor(GREEN)
        Text($r('app.string.connect_library')).fontSize(32).fontWeight(FontWeight.Bold).fontColor(INK)
          .visibility(this.screen === SonicoreScreen.Servers || this.screen === SonicoreScreen.ServerDetails ?
            Visibility.None : Visibility.Visible)
        Text($r('app.string.loading_servers')).fontSize(15).fontColor(MUTED)
          .visibility(this.screen === SonicoreScreen.Loading ? Visibility.Visible : Visibility.None)
        this.addressForm()
        this.loginForm()
        this.serverList()
        this.serverDetails()
        Text(this.message).id('serverError').fontSize(14).fontColor('#A42121').width('100%')
          .visibility(this.message ? Visibility.Visible : Visibility.None)
        Text(this.notice).fontSize(14).fontColor(MUTED).width('100%')
          .visibility(this.notice ? Visibility.Visible : Visibility.None)
        Button($r('app.string.retry')).width('100%').height(48).backgroundColor(GREEN)
          .visibility(this.screen === SonicoreScreen.StorageError ? Visibility.Visible : Visibility.None)
          .onClick(() => { this.loadServers(); })
      }
      .padding({ top: 32, bottom: 28, left: 22, right: 22 }).width('100%').constraintSize({ maxWidth: 520 })
      .alignItems(HorizontalAlign.Start)
    }
    .align(Alignment.Top).scrollBar(BarState.Auto).width('100%').height('100%').backgroundColor('#E9F0EC')
  }

  @Builder
  private serverSettingsDestination(name: string, param: Object) {
    if (name === 'ServerAdmin') {
      NavDestination() {
        if (param instanceof SonicoreAdminRoute) {
          SonicoreServerAdmin({ serverAddress: param.address, accountId: param.account,
            onBack: () => { this.libraryStack.pop(); } })
        } else {
          Text($r('app.string.admin_account_changed')).padding(20)
        }
      }.hideTitleBar(true)
    } else {
      NavDestination() {
        this.serverManagement()
      }.hideTitleBar(true).onBackPressed((): boolean => {
        if (this.busy) { return true; }
        if (this.removalAccount) { this.removalAccount = ''; this.message = ''; return true; }
        if (this.removalAddress) { this.removalAddress = ''; this.message = ''; return true; }
        if (this.screen === SonicoreScreen.Login || this.screen === SonicoreScreen.Address ||
          this.screen === SonicoreScreen.ServerDetails) {
          this.backToServersOrAddress();
          return true;
        }
        return false;
      })
    }
  }

  build() {
    Navigation(this.libraryStack) {
      if (this.activeAddress) {
        ForEach([JSON.stringify([this.activeAddress, this.activeAccount])], () => {
        SonicoreSongs({ serverAddress: this.activeAddress,
          registerStopHandler: (handler: () => void) => { this.stopHome = handler; },
          registerBackHandler: (handler: () => boolean) => { this.handleHomeBack = handler; },
           onManageServers: () => {
            this.screen = SonicoreScreen.Servers;
            this.libraryStack.pushPathByName('ServerSettings', '');
           },
           onServerAdmin: () => {
             this.libraryStack.pushPathByName('ServerAdmin', new SonicoreAdminRoute(this.activeAddress, this.activeAccount));
           },
           onSignedOut: () => { this.closeSongs(); this.screen = SonicoreScreen.Servers; } })
         }, (key: string): string => key)
      } else {
        this.serverManagement()
      }
    }
    .navDestination(this.serverSettingsDestination)
    .mode(NavigationMode.Stack)
    .hideTitleBar(true)
    .width('100%')
    .height('100%')
  }
}
