ComfyUI API + HTTPS Installer
=============================

Run:

  install.bat

This opens a simple graphical installer window (no command prompt needed).
The first screen asks whether you want to:

  1. Install
  2. Uninstall

For the text-only installer instead:

  powershell -ExecutionPolicy Bypass -File install-comfyui-api-https.ps1 -Console

For install, it explains each step in plain language, then asks which access mode you want:

  1. Local HTTPS with Caddy
  2. Anywhere HTTPS with my Tailscale account
  3. Both Caddy and Tailscale
  4. No HTTPS proxy (API only - not compatible with Autorun)

Autorun requires a secure HTTPS connection. If you need Autorun support, choose
Local HTTPS with Caddy, Anywhere HTTPS with Tailscale, or Both.

Autorun URL notes:

  - Caddy local HTTPS:
      https://localhost:8443
    Use this when Autorun runs on the same Windows PC.

  - Tailscale HTTPS:
      https://<machine>.<tailnet>.ts.net
    Use this for private remote HTTPS through your Tailscale account. The
    installer shows the detected URL at the end.

Tailscale account note:

  Tailscale requires an account. If you choose Tailscale, the installer runs
  Tailscale sign-in during setup. Sign into an existing account or create one
  if prompted. At the end, the installer shows this PC's Tailscale HTTPS URL.
  Copy and paste that URL into Autorun.

Existing Caddy/Tailscale note:

  If Tailscale is already installed, the installer reuses it and runs
  tailscale up / tailscale serve to configure this machine.

  If Caddy is already available as caddy.exe, the installer reuses it. If not,
  it downloads a local caddy.exe into the install folder.

Before installing anything, the installer prints a review screen showing:

  - Install folder
  - Selected access mode
  - ComfyUI source
  - Caddy source, if selected
  - Tailscale source, if selected
  - Login/startup behavior
  - Model and custom node download behavior
  - Whether Administrator is currently available

Nothing proceeds until you confirm. If anything looks wrong, answer N and the
installer will stop before installing ComfyUI, Caddy, Tailscale, models, or
custom nodes.

For uninstall, choose the target folder and then select from a checklist of
installer-created items to remove. The installer shows a plain-language review
of exactly what will be removed before the EULA and before any uninstall action
runs. Full ComfyUI folder removal is destructive and is unchecked by default.


Install Location
----------------

Default install folder (if you do not choose another):

  %USERPROFILE%\AI\ComfyUI-API-HTTPS

On the install folder step you can type a custom path or click Browse for both
fresh installs and existing ComfyUI folders.

When the installer updates start scripts, any existing .bat file is backed up
in the same folder as name (backup).bat before changes are made.

Generated files include:

  ComfyUI\
  python_embeded\
  bin\
  logs\
  run_api_ready.bat
  run_api_ready_background.bat
  START_LOCAL_HTTPS.bat
  START_TAILSCALE_HTTPS.bat
  Caddyfile
  installer-state.json


ComfyUI Source
--------------

The installer does not require Git by default.
The installer uses the official ComfyUI Windows portable archive by default.

ComfyUI is installed from one of these sources:

  1. Bundled payload folders:

       payload\ComfyUI
       payload\python_embeded

  2. A .7z or .zip archive URL configured in:

       config\sources.json

The default source is the official latest NVIDIA portable package:

  https://github.com/comfyanonymous/ComfyUI/releases/latest/download/ComfyUI_windows_portable_nvidia.7z

If you need AMD, Intel, or older NVIDIA CUDA builds, update comfyuiArchiveUrl
in config\sources.json using the official ComfyUI portable download links:

  https://docs.comfy.org/installation/comfyui_portable_windows

For .7z extraction, the installer first tries Windows tar.exe. If that is not
available or cannot extract the archive, install 7-Zip manually or use an
existing ComfyUI portable folder.


Runtime Security
----------------

ComfyUI is started on:

  http://127.0.0.1:8188

ComfyUI is launched with:

  --listen 0.0.0.0 --port 8188

This matches ComfyUI's host setting and means raw ComfyUI may also be reachable
from this PC's LAN IP on port 8188. Autorun should still use a secure HTTPS URL:

  https://localhost:8443
  or
  https://<machine>.<tailnet>.ts.net

Caddy, when selected, proxies:

  https://localhost:8443
  -> http://127.0.0.1:8188

Tailscale Serve, when selected, proxies:

  https://<machine>.<tailnet>.ts.net
  -> http://127.0.0.1:8188

Tailscale Funnel is not configured.


Config Files
------------

Branding (logo, welcome image, support link):

  config\branding.json

Terms and Conditions:

  config\terms.txt  (End User License Agreement / EULA)

Third-party software notices:

  config\THIRD_PARTY_NOTICES.txt

  The installer can interact with software and content that Pristina, IRLABS,
  and Autorun do not own, such as ComfyUI, Caddy, Tailscale, Python packages,
  models, and custom nodes. Users should review each project's own license and
  terms before installing or using those components.

  assets\logo.png
  assets\welcome.png

ComfyUI/Caddy/Tailscale sources:

  config\sources.json

Models:

  config\models.json

Custom nodes:

  config\custom_nodes.json

Workflows:

  config\workflows\

Settings:

  config\settings\


Model Downloads
---------------

Enabled model entries are downloaded into the configured destination.
Disabled entries are skipped.
If sha256 is provided, the installer verifies the file.

Example destination:

  ComfyUI\models\checkpoints\model.safetensors


Custom Nodes
------------

ZIP custom nodes do not require Git.
Git custom nodes are only attempted when the entry explicitly uses:

  "type": "git"

Git is never installed automatically.

Python requirements are only installed when:

  "install_requirements": true

Output is logged because custom node requirements can affect the embedded Python environment.


Logs
----

Logs are written to:

  %USERPROFILE%\AI\ComfyUI-API-HTTPS\logs

Important logs:

  install.log
  comfyui.log
  caddy.log
  caddy-trust.log
  tailscale-serve.log
  model-downloads.log
  custom-node-requirements.log
