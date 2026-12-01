# Code generation

Regenerates the platform-channel code shared by Dart and the native engines.
The generated files are checked in; regenerate after editing
`pigeons/esp_api.dart`:

```sh
cd tool/codegen
dart pub get
dart run pigeon --input pigeons/esp_api.dart
```
