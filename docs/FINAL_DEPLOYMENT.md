# OnRaasta deployment handoff

## Android image model

Use Android 9 or later. Transfer your existing `ml-training/image-model/colcar/car_defects_model.onnx` (89,677,750 bytes) to the evaluation phone's Downloads folder, for example with Quick Share. In OnRaasta open **Request Assistance → Vehicle photos → Import image model** and select the file. The app verifies the pinned SHA-256 and copies it to private storage. It survives app restarts and is removed if the app's data is erased.

Take or select a photo, choose **Analyze Image**, then tap a flagged photo to see the boxes. The displayed percentage is the model score. Apply a flat-tyre suggestion with **Confirm flat tyre suggestion**. The image analysis runs offline. Job photo attachments still follow the existing submission flow. The ColCar artifact stays out of the APK and cloud because its dataset rights are unresolved. [Upstream model and AGPL-3.0 notice](https://huggingface.co/beaunix/colcar-vision)

## Deploy the existing services

1. Build Linux images using a Docker engine with Buildx. Run these PowerShell commands from the repository root after approving the upload. Use the existing private GHCR namespace and an authorized package token. Only the project's INT8 model is included in the AI image. [GitHub Container Registry setup](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry)

   Bundle SHA-256 is `f58fc6482c10f6995a5f9679d771856d1b6f28a55297e77df9bf841d52f13382`. The image build verifies each required model file against the pinned project manifest.

   ```powershell
   Set-Location E:\OnRaasta
   $bundle = Join-Path $PWD '.task-temp\deploy\nlp-int8'
   Expand-Archive -LiteralPath '.task-temp\deploy\onraasta-distilbert-int8-38e8ec90.zip' -DestinationPath $bundle -Force
   $owner = (Read-Host 'GitHub username or organization for GHCR').Trim().ToLowerInvariant()
   $aiImage = "ghcr.io/$owner/onraasta-ai:int8-38e8ec90"
   $release = (git rev-parse --short HEAD).Trim()
   $apiImage = "ghcr.io/$owner/onraasta-backend:$release"
   docker buildx build --platform linux/amd64 --target nlp-bundle --build-context "nlp_artifact=$bundle" --tag $aiImage --load ./ai-service
   if ($LASTEXITCODE -ne 0) { throw 'AI image build failed.' }
   docker buildx build --platform linux/amd64 --tag $apiImage --load ./backend
   if ($LASTEXITCODE -ne 0) { throw 'Backend image build failed.' }
   docker login ghcr.io --username $owner
   if ($LASTEXITCODE -ne 0) { throw 'GHCR login failed.' }
   docker push $aiImage
   if ($LASTEXITCODE -ne 0) { throw 'AI image upload failed.' }
   docker push $apiImage
   ```

2. In the existing Northflank AI deployment service, select **External image** and supply the AI image, preferably pinned by the digest printed by `docker push`. Configure the private pull credential, keep the existing allocation, and point HTTP at port `8000`. Use `/health` for liveness and `/ready` for readiness. Set runtime secret `INTERNAL_API_KEY` to the same random 32–128 character hex or base64url value as the backend. The image supplies `ONRAASTA_TEXT_ONLY=1`, `ONRAASTA_DIAGNOSIS_MODEL_DIR=/opt/onraasta/model`, `ONRAASTA_DIAGNOSIS_VARIANT=int8`, `ONRAASTA_DIAGNOSIS_PROFILE=low-memory`, `ONRAASTA_DIAGNOSIS_THREADS=1` and `ONRAASTA_DIAGNOSIS_CONCURRENCY=1`. Leave `ONRAASTA_IMAGE_MODELS` unset. Wait for the deployed AI service's HTTPS `/ready` response to report `ready`. [Northflank deployment source](https://northflank.com/docs/v1/application/run/change-deployment-source)

3. Deploy the backend image in the existing Northflank backend deployment service on port `5000`, or use its established source-based pipeline if the service type requires it. Set `AI_SERVICE_URL=https://site--onraasta-ai--dmk822xk58n7.code.run` and matching `INTERNAL_API_KEY`. Retain existing `MONGODB_URI` (or `MONGO_URI`), `JWT_SECRET`, `JWT_REFRESH_SECRET` and current production configuration. Include `https://onraasta-admin.vercel.app` in `CORS_ORIGINS`. For existing push delivery retain `FCM_ENABLED=true` and the `FIREBASE_SERVICE_ACCOUNT_JSON` secret. Leave `DEV_OTP` unset and retain the existing production provider policy. New phone verification depends on a configured production provider.

4. In the existing Vercel Admin project set the production build variable `NEXT_PUBLIC_ADMIN_API_URL=https://site--onraasta-backend--dmk822xk58n7.code.run/api/admin`. To deploy the local Admin source with your authorized Vercel CLI, stage the committed Admin source with the following commands. If the project's Root Directory is empty, use `$adminStage` for both CLI commands. Select the existing Admin project when linking.

   ```powershell
   $release = (git rev-parse --short HEAD).Trim()
   $vercelStage = Join-Path $PWD ".task-temp/deploy/vercel-$release"
   $adminStage = Join-Path $vercelStage 'admin'
   $adminArchive = Join-Path $PWD ".task-temp/deploy/admin-$release.zip"
   git archive --format=zip --output="$adminArchive" HEAD -- admin/app admin/lib admin/package.json admin/package-lock.json admin/next.config.mjs admin/postcss.config.mjs admin/tailwind.config.ts admin/tsconfig.json admin/.eslintrc.json
   if ($LASTEXITCODE -ne 0) { throw 'Admin source packaging failed.' }
   Expand-Archive -LiteralPath $adminArchive -DestinationPath $vercelStage -Force
   vercel link --cwd $vercelStage
   vercel --prod --cwd $vercelStage
   ```

## Build the evaluation APK

Keep the existing SDK, Maps configuration, client-only `mobile/.env` and `mobile/android/app/google-services.json`. On this machine use the fresh Gradle cache if the default cache still reports unreadable transform metadata.

```powershell
Set-Location E:\OnRaasta\mobile
$env:JAVA_HOME = 'C:\Program Files\Android\Android Studio\jbr'
$env:GRADLE_RO_DEP_CACHE = "$env:USERPROFILE\.gradle\caches"
$env:GRADLE_USER_HOME = 'E:\OnRaasta\.task-temp\deploy\gradle-home'
& 'C:\flutter\bin\flutter.bat' pub get
if ($LASTEXITCODE -ne 0) { throw 'Flutter dependency resolution failed.' }
& 'C:\flutter\bin\flutter.bat' build apk --release --no-pub --dart-define=ONRAASTA_SERVER_URL=https://site--onraasta-backend--dmk822xk58n7.code.run
```

The APK output is `E:\OnRaasta\mobile\build\app\outputs\flutter-apk\app-release.apk`. The project currently uses debug signing for local release APK installs. Text and voice diagnosis use the authenticated backend proxy. The Android image path uses the imported file.

The Flutter debug bundle and Gradle `:app:compileDebugKotlin` completed successfully. The Gradle run used the workspace cache above after the default cache reported unreadable transform metadata. Release packaging, device inference, and cloud deployment remain for the handoff.
