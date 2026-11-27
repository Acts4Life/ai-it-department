# Start, stop and inspect a self-hosted Paperclip. Run from this folder.
# Expects the Paperclip source cloned into ./paperclip-src (git clone https://github.com/paperclipai/paperclip paperclip-src)
# and a .env next to this script with Paperclip's own secrets (see Paperclip's docs). This script never prints .env.
param([ValidateSet('build', 'up', 'down', 'logs', 'status')][string]$Action = 'status')
Set-Location $PSScriptRoot
# On Windows without Docker Desktop, Podman's Docker-compatible API works: point DOCKER_HOST at its pipe.
if ($IsWindows -and -not $env:DOCKER_HOST) { $env:DOCKER_HOST = 'npipe:////./pipe/docker_engine' }
$f = @('-f', 'paperclip-src/docker/docker-compose.quickstart.yml', '-f', 'compose.override.yml', '--env-file', '.env', '-p', 'paperclip')
switch ($Action) {
  # The empty build arg matters on Podman: it treats the Dockerfile's "" default as literal quote characters.
  'build'  { Set-Location paperclip-src; podman build --target production --build-arg PAPERCLIP_BUILD_COMMIT= -t paperclip-local . }
  'up'     { docker compose @f up -d --no-build }
  'down'   { docker compose @f down }
  'logs'   { docker compose @f logs --tail 80 }
  'status' { docker compose @f ps }
}
