// Run the extension host's actual result parser, including its field allowlist.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

const source = new URL('../rust_backend/crates/extensions/src/provider.js', import.meta.url);
const factory = runInNewContext(readFileSync(source, 'utf8'));
const parser = factory({
  providerTrim: value => value.trim(),
  providerAudioTraits: () => [],
  providerInteger: value => Math.trunc(value),
  logOpaqueType: () => '',
  quoteJSON: JSON.stringify,
}, {
  goString: String, exportValue: value => value, serialize: JSON.stringify,
  isMap: value => typeof value === 'object',
});
const song = {
  id: 'local-fixture',
  name: 'Quiet Lake',
  artists: 'Example Artist',
  durationMs: 180000,
  streamUrl: 'https://example.test/full',
  previewUrl: 'https://example.test/clip',
  audioQuality: 'FLAC',
};
for (const method of ['searchTracks', 'customSearch', 'getTrack', 'getAlbum']) {
  const result = JSON.parse(parser.parse(method,
    method === 'getAlbum' ? {tracks: [song]} : method === 'getTrack' ? song : [song]));
  assert.equal(result.parseError, undefined, method + " " + result.parseError);
  const row = result.value?.tracks?.[0] ?? result.value?.[0] ?? result.value;
  assert.equal(row.stream_url, song.streamUrl, method);
  assert.equal(row.preview_url, song.previewUrl, method);
  assert.equal(row.audio_quality, song.audioQuality, method);
}
const preview = JSON.parse(parser.parse('getTrack', { ...song, isPreview: true }));
assert.equal(preview.value.is_preview, true);
const plain = JSON.parse(parser.parse('getTrack', { id: 'metadata-only' }));
assert.equal(plain.value.stream_url, undefined);
console.log('PASS: extension search, song, album and preview metadata');
