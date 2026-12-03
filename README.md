# AuraTV — Player IPTV Estilo Apple TV (Windows & Android TV 14)

Player IPTV multiplataforma com interface fluida inspirada no **Apple TV (tvOS)**, projetado para máxima fidelidade de vídeo e áudio em **Windows (10/11 x64)** e **Android TV 14 (API 34)**.

## Arquitetura de Motores Nativos

| Plataforma | Motor Principal | Vídeo & HDR | Áudio Multicanal & Espacial | Recursos Exclusivos |
| :--- | :--- | :--- | :--- | :--- |
| **Android TV 14 (API 34)** | **AndroidX Media3 (ExoPlayer 1.5.1)** via `SurfaceView` nativo | 4K60 HEVC/AV1/VP9, **Dolby Vision (Perfis 5/7/8)**, **HDR10 / HDR10+ / HLG** | HDMI Passthrough: **Dolby Atmos (E-AC-3 JOC)**, **TrueHD**, AC-3, DTS, DTS-HD MA, 5.1 e 7.1 | **Match Content Frame Rate** (23.976/24/50/60 Hz via API 34), `LEANBACK_LAUNCHER`, consulta HDMI via `getDirectProfilesForAttributes` |
| **Windows (x64)** | **libmpv (`media_kit`)** com `vo=gpu-next` (D3D11/Vulkan) | 4K HEVC/AV1/H.264, `d3d11va`/`nvdec`, **HDR10 / Dolby Vision** (`target-colorspace-hint`) | **WASAPI Exclusive Passthrough** (`ac3,eac3,dts,dts-hd,truehd`) + 5.1 / 7.1 / Atmos | Reconexão automática para IPTV, buffer de 150 MiB, controle por teclado e mouse |

## Formatos IPTV Suportados

- **Listas M3U / M3U8**: `#EXTINF`, `tvg-id`, `tvg-logo`, `group-title`, `catchup-days`, `#EXTVLCOPT` (`User-Agent` e `Referer`), `#KODIPROP` (DRM Widevine / ClearKey / PlayReady).
- **Xtream Codes API**: Autenticação (`player_api.php`), TV ao Vivo, Filmes VOD, Séries e geração automática de URL XMLTV EPG.
- **EPG XMLTV**: Parser nativo para programação atual e próxima.
- **Protocolos de Stream**: HLS (`.m3u8`), MPEG-DASH (`.mpd`), MPEG-TS (`.ts`), RTSP, MKV, MP4.

## Como Compilar (Sem Instalar Ferramentas Locais)

O projeto já inclui o workflow `.github/workflows/build.yml`:
1. Crie um repositório no GitHub e faça upload dos arquivos deste projeto.
2. Acesse a aba **Actions** no GitHub e execute **Build AuraTV (Windows x64 & Android TV 14)**.
3. Baixe os artefatos prontos: `AuraTV-Windows-x64.zip` e `AuraTV-AndroidTV14-APK` (`app-release.apk`).

## Compilação Local (Opcional)

```bash
flutter create --platforms=windows,android --org com.auratv .
flutter pub get
flutter run -d windows
# ou para Android TV 14 via ADB:
flutter build apk --release --target-platform android-arm64
```
