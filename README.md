# Froggy

**Created by SuperAMAN**

Froggy is an open-source Liquid Glass high-resolution music player for Android, built with Flutter and Rust.

## Highlights
- **Liquid Glass & AMOLED Pure Black UI:** Floating 4-tab Liquid Glass navigation (`Home`, `Library`, `Repo`, `Search`) enabled out of the box.
- **Instant Tap-to-Stream Playback:** Tap a track to play its local copy or a compatible provider stream. If the provider offers only a preview, Froggy plays it as a preview. Downloads remain a separate action.
- **Hi-Res Audio Engine:** Lossless playback (FLAC, ALAC, WAV, AIFF, Opus, MP3), Direct USB DAC output, AutoMix, ReplayGain, Parametric EQ, and synced lyrics.
- **Extensions & Network Storage:** Supports decentralized `.sflx` extension repositories plus SMB, WebDAV, HTTP/HTTPS, and Subsonic/OpenSubsonic servers.
- **Auto-Updates:** Built-in GitHub Releases update checker pointing to [`amangamer8529-dev/AuraMornye`](https://github.com/amangamer8529-dev/AuraMornye/releases).

## License
Licensed under the GNU Lesser General Public License v3.0 only (`LGPL-3.0-only`) together with the incorporated GNU GPL v3.0 terms. See `LICENSE`, `COPYING`, and `NOTICE` for full open-source attribution and terms.

## Signatures and updates

Froggy installs as `com.amangamer.froggy`. Each successful Android build
publishes the APK, its SHA-256 file checksum and its actual signing certificate
fingerprint in [Releases](https://github.com/amangamer8529-dev/AuraMornye/releases).
For seamless updates, all builds must use the same private signing key. Configure
the four existing signing secrets; development/debug signatures are not a stable
release identity.

## Original project and attribution

Froggy is maintained by SuperAMAN and is based on the open-source Mornye
project by zarzet and its contributors. Original copyright, licenses,
contributor credits and third-party notices remain intact. The following is
the upstream project's verification identity, kept for the upstream signer
audit. It is **not** the Froggy package or its signing fingerprint.

```text
com.zarz.mornye
B2:3D:FB:B1:15:EF:3A:8E:10:02:8F:72:A1:F8:91:EF:00:38:D6:EE:93:E8:F4:D9:05:DA:04:CC:A9:9D:73:16
```

## Streaming sources

Extensions can supply an authorized direct HTTP(S) audio URL as `stream_url`
in their track or Home-feed metadata. An extension that declares
`capabilities.streamPlayback: true` can also implement the
`resolveStream({id})` action and return a `stream_url`. Existing
`preview_url` and deferred-preview actions remain available for previews.
Froggy does not automatically download a track when playback is unavailable.
Full-track streaming and available audio quality depend on the chosen provider.
