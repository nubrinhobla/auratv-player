# Nexo TV (edição alternativa)

Player IPTV com foco em navegação por controle remoto, perfis, favoritos, busca global, prateleiras de filmes e séries, TV ao vivo, EPG, reprises/catch-up, downloads e DVR. Esta edição fica isolada em `nexotv/`; o projeto AuraTV na raiz permanece separado.

## Plataformas

- **Windows x64**: `flutter create --platforms=windows --org com.nexotv --project-name nexotv_player .`, depois `flutter pub get` e `flutter build windows --release`.
- **Android TV 14**: gere a estrutura Android com Flutter (`flutter create --platforms=android --org com.nexotv --project-name nexotv_player .`), preservando o manifesto, os ícones e o código nativo em `android/app/src/main`, e compile os APKs com `flutter build apk --release --split-per-abi --target-platform android-x64,android-arm64,android-arm`.
- **Android telefone (POCO X6 5G)**: use o mesmo app Flutter com layout responsivo de telefone, barras do sistema visíveis e navegação compacta. Para o aparelho POCO X6 5G, gere o APK arm64: `flutter build apk --release --target-platform android-arm64`. O app requer Android API 24 ou superior.
- **Android KitKat 4.4 (API 19)**: `cd auratv_kitkat && gradle assembleRelease`. É o cliente nativo legado, separado do app Flutter, com launcher icon próprio.

## Paridade e limites por plataforma

Windows e Android TV/telefone usam a mesma camada Flutter de catálogo, navegação e recursos do app; o player é nativo em cada plataforma (libmpv no Windows e Media3 no Android). HDR, áudio passthrough, taxa de quadros e janelas de timeshift dependem do hardware, do sistema e do formato que o provedor entrega. No Android, o controle de timeshift só informa uma janela se a origem expuser uma janela dinâmica e seekable; MPEG-TS direto recebe uma política de retry limitada, enquanto HLS e VOD mantêm a política padrão.

O KitKat é um cliente Java separado para API 19. Ele preserva navegação, M3U/Xtream, favoritos, pesquisa, histórico/retomada, episódios e controles de reprodução/faixas, mas não tem paridade integral com as telas Flutter: EPG/catch-up avançado, downloads, DVR, perfis/backup e multiview continuam indisponíveis nessa versão legada. A API 19 também não pode oferecer os caminhos modernos de HDR, passthrough e troca de frame rate do Android TV 14.

O workflow `Build Nexo TV` automatiza testes Flutter e as compilações. A primeira compilação requer Flutter/Android SDK ou Gradle conforme a plataforma.
