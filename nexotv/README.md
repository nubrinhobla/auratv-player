# Nexo TV (edição alternativa)

Player IPTV com foco em navegação por controle remoto, perfis, favoritos, busca global, prateleiras de filmes e séries, TV ao vivo, EPG, reprises/catch-up, downloads e DVR. Esta edição fica isolada em `nexotv/`; o projeto AuraTV na raiz permanece separado.

## Plataformas

- **Windows x64**: `flutter create --platforms=windows --org com.nexotv --project-name nexotv_player .`, depois `flutter pub get` e `flutter build windows --release`.
- **Android TV 14**: gere a estrutura Android com Flutter (`flutter create --platforms=android --org com.nexotv --project-name nexotv_player .`), preservando o manifesto, os ícones e o código nativo em `android/app/src/main`, e compile os APKs com `flutter build apk --release --split-per-abi --target-platform android-x64,android-arm64,android-arm`.
- **Android telefone (POCO X6 5G)**: use o mesmo app Flutter com layout responsivo de telefone, barras do sistema visíveis e navegação compacta. Para o aparelho POCO X6 5G, gere o APK arm64: `flutter build apk --release --target-platform android-arm64`. O app requer Android API 24 ou superior.
- **Android KitKat 4.4 (API 19)**: `cd auratv_kitkat && gradle assembleRelease`. É o cliente nativo legado, separado do app Flutter, com launcher icon próprio.

O workflow `Build Nexo TV` automatiza testes Flutter e as três compilações. A primeira compilação requer Flutter/Android SDK ou Gradle conforme a plataforma.
