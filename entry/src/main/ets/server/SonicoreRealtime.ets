import { webSocket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';

interface SonicoreRealtimeEvent {
  event: string;
  revision?: number;
}

export class SonicoreRealtime {
  private socket?: webSocket.WebSocket;
  private retry: number = -1;
  private deadline: number = -1;
  private delay: number = 1000;
  private endpoint: string = '';
  private token: string = '';

  update(address: string, token: string, onQueue: (revision?: number) => void): void {
    const endpoint = address.replace(/^http/i, 'ws').replace(/\/+$/, '') + '/ws';
    if (token && this.endpoint === endpoint && this.token === token) { return; }
    this.stop();
    if (!token) { return; }
    this.endpoint = endpoint;
    this.token = token;
    this.connect(onQueue);
  }

  stop(): void {
    this.endpoint = '';
    this.token = '';
    this.delay = 1000;
    clearTimeout(this.retry);
    clearTimeout(this.deadline);
    this.release();
  }

  private release(): void {
    const connection = this.socket;
    this.socket = undefined;
    if (!connection) { return; }
    try {
      connection.off('message');
      connection.off('error');
      connection.off('close');
      connection.close().catch(() => {});
    } catch (_) {}
  }

  private connect(onQueue: (revision?: number) => void): void {
    if (!this.token || this.socket) { return; }
    const connection = webSocket.createWebSocket();
    this.socket = connection;
    const failed = (): void => {
      if (this.socket !== connection) { return; }
      clearTimeout(this.deadline);
      this.release();
      this.retry = setTimeout(() => { this.connect(onQueue); }, this.delay + Math.random() * 500);
      this.delay = Math.min(this.delay * 2, 30000);
    };
    this.deadline = setTimeout(failed, 10000);
    try {
      connection.on('error', failed);
      connection.on('close', failed);
      connection.on('message', (error: BusinessError, data: string | ArrayBuffer): void => {
        if (error?.code || this.socket !== connection || data === undefined || data === null) { return; }
        let message: SonicoreRealtimeEvent;
        try {
          const text = typeof data === 'string' ? data : util.TextDecoder.create('utf-8')
            .decodeToString(new Uint8Array(data));
          message = JSON.parse(text);
        } catch (_) { return; }
        if (message?.event === 'ready') {
          clearTimeout(this.deadline);
          this.delay = 1000;
          onQueue();
        } else if (message?.event === 'queue.changed' && typeof message.revision === 'number' &&
          Number.isSafeInteger(message.revision) && message.revision > 0) {
          onQueue(message.revision);
        }
      });
      connection.connect(this.endpoint, {
        protocol: `sonicore.realtime.v1, sonicore.session.${this.token}`
      }).then((connected: boolean): void => {
        if (this.socket !== connection) { connection.close().catch(() => {}); }
        else if (!connected) { failed(); }
      }).catch(failed);
    } catch (_) { failed(); }
  }
}
