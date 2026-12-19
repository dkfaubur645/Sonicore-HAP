import { SonicoreTrack } from './server/SonicoreClient';

export function sonicorePerformers(track: SonicoreTrack): string {
  const names = new Set<string>();
  for (const artist of track.artists ?? []) {
    if (artist?.role !== 'performer') { continue; }
    const name = artist.name?.trim() || artist.artist?.name?.trim() || '';
    if (name) { names.add(name); }
  }
  return Array.from<string>(names).join(' / ');
}
