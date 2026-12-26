# Publicación en tiendas

Todo lo que se pudo preparar sin tus cuentas está aquí. Lo marcado **(tú)** requiere tu sesión o tus datos legales.

## Archivos
| Qué | Dónde |
|---|---|
| Android App Bundle firmado | `build/app/outputs/bundle/release/app-release.aab` (`flutter build appbundle --release`) |
| Archivo iOS | `build/ios/archive/Runner.xcarchive` (`flutter build ipa --release --export-options-plist=ios/store/ExportOptions.plist`) |
| Textos de la ficha (es / en) | `listing.md` |
| Política de privacidad | `privacy-policy.md` (falta tu correo de soporte y publicarla en una URL) |
| Capturas iPhone 6,9" (1320×2868), sin personas (escena virtual) | `screenshots/ios/` |
| Capturas Android (1080×1920) | `screenshots/android/` |
| Gráfico destacado Play (1024×500) | `feature_graphic.png` |
| Ícono 1024² | `../../assets/brand/icon.png` |

## Clave de subida de Android
- Keystore: `~/.socialmaker/upload-keystore.jks` (alias `upload`), contraseñas en `~/.socialmaker/key.properties` y `android/key.properties` (ignorado por git).
- SHA-256: `1F:A5:B7:09:20:5A:AC:36:61:D1:C8:DC:E9:8C:9C:0E:D6:8D:6E:EF:D4:02:0D:9E:18:41:F5:F8:68:EA:30:89`
- **(tú)** Guárdala en tu gestor de contraseñas y bórrala de `~/.socialmaker` cuando la tengas a salvo. Activa *Play App Signing* (por defecto): Google guarda la clave de la app; esta es solo la de subida y se puede resetear si se pierde.

## Google Play — com.edwinrubio.social_maker
1. **(tú)** Play Console → Crear app: "SocialMaker", app, gratis, idioma es-419.
2. **(tú)** Contenido de la app: política de privacidad (URL), anuncios: no, acceso: sin login, clasificación IARC, público objetivo 13+, **seguridad de los datos: no se recopilan ni comparten datos**, permisos de cámara/micrófono justificados por la función principal.
3. **(tú)** Ficha principal: textos de `listing.md`, ícono 512² (`assets/brand/icon.png` reducido), gráfico destacado, capturas.
4. **(tú)** Producción → Crear versión → subir `app-release.aab` (la primera subida tiene que ser manual en la consola) → Enviar a revisión.
   - Si tu cuenta de desarrollador personal es posterior a nov-2023, Google exige antes una **prueba cerrada con 12 testers durante 14 días**; sin eso el botón de producción no aparece.

## App Store — com.edwinrubio.socialMaker
1. **(tú)** Xcode → Settings → Accounts: inicia sesión con tu Apple ID del equipo 5MJD5LZ348 (ahora Xcode no tiene cuenta y no puede crear el perfil de distribución).
2. **(tú)** App Store Connect → Apps → + Nueva app: iOS, "SocialMaker", es-MX, bundle `com.edwinrubio.socialMaker`, SKU `socialmaker`.
3. Subir el build (puedo hacerlo yo cuando estén 1 y 2):
   `xcodebuild -exportArchive -archivePath build/ios/archive/Runner.xcarchive -exportOptionsPlist ios/store/ExportOptions.plist -exportPath build/ios/ipa -allowProvisioningUpdates` con `destination` = `upload`, o Xcode → Organizer → Distribute App.
4. **(tú)** Ficha: textos, capturas, URL de privacidad, URL de soporte, categoría Foto y video, clasificación 4+, **Privacidad de la app: "No se recopilan datos"**, cifrado: ya declarado (`ITSAppUsesNonExemptEncryption = NO`).
5. **(tú)** Elegir el build → Enviar a revisión.

## Publicar desde GitHub Actions

| Paso | Quién | Qué pasa |
|---|---|---|
| Pull request a `main` | cualquiera | `ci.yml` y `security.yml`: análisis, tests, builds, secretos, dependencias, CodeQL |
| Tag `vX.Y.Z` (igual a `pubspec.yaml`, con el build subido) | admin | `release.yml`: compila sin secretos y espera aprobación de `store-upload` |
| Aprobar `store-upload` | **(tú)** | Firma y sube a prueba interna de Play y a TestFlight |
| Actions → *Publish to the stores* → elegir el tag | **(tú)** | `promote.yml` espera aprobación de `production` |
| Aprobar `production` | **(tú)** | Play: producción escalonada (10 % por defecto). App Store: envía a revisión; al aprobarla, tú pulsas *Publicar* |

Las novedades de cada versión salen de `release_notes/{es,en,pt}.txt`.

### Configuración inicial (una vez)

**1. Ajustes del repo** (después del primer push, para que existan los checks): `tool/ci/harden_repo.sh`

**2. Google Play, sin clave guardada** (Workload Identity Federation). En un proyecto de Google Cloud:

```bash
PROJECT=<id-del-proyecto>
NUMBER=$(gcloud projects describe $PROJECT --format='value(projectNumber)')
gcloud services enable androidpublisher.googleapis.com iamcredentials.googleapis.com sts.googleapis.com --project $PROJECT
gcloud iam service-accounts create play-publisher --project $PROJECT
gcloud iam workload-identity-pools create github --location global --project $PROJECT
gcloud iam workload-identity-pools providers create-oidc socialmaker \
  --location global --workload-identity-pool github --project $PROJECT \
  --issuer-uri https://token.actions.githubusercontent.com \
  --attribute-mapping 'google.subject=assertion.sub,attribute.repository_id=assertion.repository_id' \
  --attribute-condition "assertion.repository_id == '1432365777' && assertion.ref.startsWith('refs/tags/v')"
gcloud iam service-accounts add-iam-policy-binding play-publisher@$PROJECT.iam.gserviceaccount.com --project $PROJECT \
  --role roles/iam.workloadIdentityUser \
  --member "principalSet://iam.googleapis.com/projects/$NUMBER/locations/global/workloadIdentityPools/github/attribute.repository_id/1432365777"
gh variable set PLAY_SERVICE_ACCOUNT --body "play-publisher@$PROJECT.iam.gserviceaccount.com"
gh variable set GCP_WORKLOAD_IDENTITY_PROVIDER --body "projects/$NUMBER/locations/global/workloadIdentityPools/github/providers/socialmaker"
```

Luego, en Play Console → *Usuarios y permisos*, invita a ese correo de servicio **solo para SocialMaker**, con permiso de publicar en pruebas y en producción.

**3. Clave de App Store Connect:** *Usuarios y acceso → Integraciones → Claves de equipo*, rol **App Manager** (no Admin). El `.p8` se descarga una sola vez.

**4. Certificado y perfil de Apple:** en Xcode → *Settings → Accounts → Manage Certificates → + Apple Distribution*, y expórtalo desde Llaveros como `.p12` con contraseña. En developer.apple.com → *Profiles* crea uno de tipo **App Store Connect** para `com.edwinrubio.socialMaker` con ese certificado. Ambos vencen al año.

**5. Secretos.** Van en los environments, no en el repo, y solo los escribes tú:

```bash
E="--env store-upload"
base64 < ~/.socialmaker/upload-keystore.jks | gh secret set ANDROID_KEYSTORE_BASE64 $E
gh secret set ANDROID_KEYSTORE_PASSWORD $E     # lo pide sin mostrarlo
gh secret set ANDROID_KEY_PASSWORD $E
gh secret set ANDROID_KEY_ALIAS $E --body upload
base64 < distribution.p12 | gh secret set IOS_DIST_CERT_P12_BASE64 $E
gh secret set IOS_DIST_CERT_PASSWORD $E
base64 < SocialMaker.mobileprovision | gh secret set IOS_PROFILE_BASE64 $E
for env in store-upload production; do
  gh secret set ASC_KEY_ID --env $env
  gh secret set ASC_ISSUER_ID --env $env
  gh secret set ASC_KEY_P8 --env $env < AuthKey_XXXX.p8
done
```

**6. Declaraciones de privacidad:** Crashlytics envía datos de fallos, así que "no se recopilan datos" ya no es correcto en ninguna de las dos tiendas. Actualízalas antes de publicar 1.3.1 o posterior.

### Sacar una versión

```bash
# en un PR: subir `version:` en pubspec.yaml (nombre y build) y editar release_notes/
git switch main && git pull
git tag v1.3.2 && git push origin v1.3.2
```

### Pods de onnxruntime

`download.onnxruntime.ai` tiene el certificado roto ([microsoft/onnxruntime#34408](https://github.com/microsoft/onnxruntime/issues/34408)). `tool/ci/seed_onnxruntime_pods.sh` toma los dos pods del release `ci-deps-onnxruntime-1.28.0` de este repo y solo acepta los SHA-256 fijados en el script.

## Para revisión (notas al revisor)
"No requiere cuenta. Graba manteniendo o tocando el botón rojo; toca ✓ para unir. Los subtítulos (iPhone) usan reconocimiento de voz en el dispositivo; no se envían datos a servidores."
