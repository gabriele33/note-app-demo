NOTE-APP by AHT the best 2026  -  GUIDA RAPIDA (Windows/Mac/Linux)

A) SUPABASE (5 minuti)
 1. Supabase > SQL Editor > incolla supabase/setup.sql > Run.
 2. Authentication > Providers > Email: per provare subito disattiva "Confirm email".
 3. Settings > API: copia "Project URL" e "anon public key" e incollali in lib/main.dart (prime righe).
 4. Nuovi codici: Table Editor > activation_codes > Insert row (solo la colonna "code").

B) CREARE L'APK
 1. Installa Flutter (flutter.dev/docs/get-started/install) + Android Studio (per l'SDK Android).
 2. Nel terminale:
      flutter create --platforms=android --org com.aht --project-name note_app .
    (dentro la cartella note_app: NON sovrascrive lib/ e pubspec.yaml? Se chiede, tieni i tuoi file;
     se li sovrascrive, ricopia lib/main.dart e pubspec.yaml da questo pacchetto.)
      python3 patch_android.py
      flutter pub get
      dart run flutter_launcher_icons
      flutter build apk --release
 3. L'APK e' in build/app/outputs/flutter-apk/app-release.apk -> copialo sul telefono e installalo
    (consenti "installa da origini sconosciute").

C) SUL TELEFONO
 - Accetta i permessi Notifiche, Microfono e Sveglie/allarmi.
 - Su Xiaomi/Samsung/Huawei: Impostazioni > App > NOTE-APP > Batteria > "Nessuna restrizione",
   altrimenti i promemoria possono arrivare in ritardo.
