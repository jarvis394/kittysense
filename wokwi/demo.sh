#!/usr/bin/env bash
# Self-contained local demo stack for the Wokwi Pico W + BMP280 presentation:
#   Wokwi (browser) --[test.mosquitto.org]--> Mosquitto bridge -> Home Assistant -> InfluxDB -> Grafana
#
# Usage:
#   wokwi/demo.sh [up|down|status|logs [mq|ha|influx|grafana]]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# shellcheck disable=SC1091
source wokwi/common.sh

CMD="${1:-up}"
ID="ksdemo"
NET="${ID}-net"
STATE="${ROOT}/wokwi/.demo_state"

DEMO_PREFIX="${DEMO_PREFIX:-$DEFAULT_DEMO_PREFIX}"
BRIDGE_HOST="${BRIDGE_HOST:-$DEFAULT_BRIDGE_HOST}"
BRIDGE_PORT="${BRIDGE_PORT:-$DEFAULT_BRIDGE_PORT}"
MQ_PORT="${DEMO_MQTT_PORT:-1883}"
HA_PORT="${DEMO_HA_PORT:-8123}"
IFX_PORT="${DEMO_INFLUX_PORT:-8086}"
GF_PORT="${DEMO_GRAFANA_PORT:-3000}"
HOLD_S="${DEMO_HOLD_S:-5}"
HA_IMAGE="${HA_IMAGE:-ghcr.io/home-assistant/home-assistant:stable}"

MQ_USER="kittysense"
MQ_PASS="kittysense-demo"
IFX_TOKEN="kittysense-demo-token"
GF_PASS="kittysense"
HA_URL="http://localhost:${HA_PORT}"
GRAFANA_URL="http://localhost:${GF_PORT}/d/kittysense-bed/kittysense-cat-bed?orgId=1&var-bed=bed1&from=now-5m&to=now&refresh=5s"

log() { echo "[$(date +%H:%M:%S)] $*"; }

stop_stack() {
  docker rm -f "${ID}-mq" "${ID}-ha" "${ID}-influx" "${ID}-grafana" >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
}

wait_http() {
  local url="$1" tries="$2"
  for _ in $(seq "$tries"); do
    curl -sf -o /dev/null "$url" && return 0
    sleep 2
  done
  echo "ERROR: timeout waiting for $url" >&2
  return 1
}

case "$CMD" in
  down)
    log "Stopping demo stack..."
    stop_stack
    rm -rf "$STATE"
    log "Demo stack stopped."
    exit 0
    ;;
  status)
    docker ps --filter "name=${ID}-" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
    echo
    echo "Grafana (live): ${GRAFANA_URL}"
    echo "Home Assistant: ${HA_URL}"
    echo "Wokwi prefix:   ${DEMO_PREFIX} (via ${BRIDGE_HOST}:${BRIDGE_PORT})"
    exit 0
    ;;
  logs)
    shift || true
    docker logs -f "${ID}-${1:-mq}"
    exit 0
    ;;
  up)
    ;;
  *)
    echo "Usage: $0 [up|down|status|logs [mq|ha|influx|grafana]]" >&2
    exit 1
    ;;
esac

command -v docker >/dev/null || { echo "ERROR: docker not found" >&2; exit 1; }
command -v python3 >/dev/null || { echo "ERROR: python3 not found" >&2; exit 1; }

log "Resetting previous demo containers (if any)..."
stop_stack
rm -rf "$STATE"
mkdir -p "$STATE/mq" "$STATE/ha/packages" "$STATE/ha/.storage"

log "Creating network ${NET} and Mosquitto config..."
docker network create "$NET" >/dev/null

{
  cat <<CONF
allow_anonymous false
password_file /mosquitto/config/passwd
log_dest stdout
log_type error
log_type warning
log_type notice

listener 1883 0.0.0.0
protocol mqtt
CONF
  emit_wokwi_bridge_conf "$BRIDGE_HOST" "$BRIDGE_PORT" "$DEMO_PREFIX" "ksdemo-bridge"
} > "$STATE/mq/mosquitto.conf"

docker run --rm -v "$STATE/mq:/mosquitto/config" -e U="$MQ_USER" -e P="$MQ_PASS" eclipse-mosquitto:2 \
  sh -c 'mosquitto_passwd -b -c /mosquitto/config/passwd "$U" "$P" && chown mosquitto /mosquitto/config/passwd && chmod 0700 /mosquitto/config/passwd'

log "Starting Mosquitto (:${MQ_PORT}), InfluxDB (:${IFX_PORT}), Grafana (:${GF_PORT})..."
docker run -d --name "${ID}-mq" --network "$NET" --network-alias mosquitto \
  -p "${MQ_PORT}:1883" \
  -v "$STATE/mq:/mosquitto/config" \
  eclipse-mosquitto:2 >/dev/null

docker run -d --name "${ID}-influx" --network "$NET" --network-alias influxdb \
  -p "${IFX_PORT}:8086" \
  -e DOCKER_INFLUXDB_INIT_MODE=setup \
  -e DOCKER_INFLUXDB_INIT_USERNAME=kittysense \
  -e DOCKER_INFLUXDB_INIT_PASSWORD=kittysense-demo \
  -e DOCKER_INFLUXDB_INIT_ORG=kittysense \
  -e DOCKER_INFLUXDB_INIT_BUCKET=kittysense \
  -e DOCKER_INFLUXDB_INIT_ADMIN_TOKEN="$IFX_TOKEN" \
  influxdb:2 >/dev/null

docker run -d --name "${ID}-grafana" --network "$NET" \
  -p "${GF_PORT}:3000" \
  -e GF_SECURITY_ADMIN_PASSWORD="$GF_PASS" \
  -e GF_AUTH_ANONYMOUS_ENABLED=true \
  -e GF_AUTH_ANONYMOUS_ORG_ROLE=Viewer \
  -e INFLUX_URL=http://influxdb:8086 \
  -e INFLUX_DB=kittysense \
  -e INFLUX_TOKEN="$IFX_TOKEN" \
  -v "$ROOT/grafana/provisioning:/etc/grafana/provisioning:ro" \
  -v "$ROOT/grafana/dashboards:/var/lib/grafana/dashboards/kittysense:ro" \
  grafana/grafana-oss:latest >/dev/null

cp ha/packages/*.yaml "$STATE/ha/packages/"
cp ha/influxdb.yaml "$STATE/ha/influxdb.yaml"
cp ha/secrets.yaml.example "$STATE/ha/secrets.yaml"
cat > "$STATE/ha/configuration.yaml" <<'YAML'
default_config:

homeassistant:
  name: kittysense-demo
  packages: !include_dir_named packages

recorder:
  db_url: sqlite:////tmp/home-assistant_v2.db
  commit_interval: 1

influxdb: !include influxdb.yaml

logger:
  default: warning
YAML

cat > "$STATE/ha/.storage/core.config_entries" <<JSON
{"version":1,"minor_version":1,"key":"core.config_entries","data":{"entries":[
 {"entry_id":"kittysensedemomqtt0000000000000","version":1,"minor_version":1,"domain":"mqtt",
  "title":"mosquitto","data":{"broker":"mosquitto","port":1883,"username":"${MQ_USER}","password":"${MQ_PASS}","discovery":false},
  "options":{},"pref_disable_new_entities":false,"pref_disable_polling":false,
  "source":"user","unique_id":null,"disabled_by":null}]}}
JSON

log "Starting Home Assistant (:${HA_PORT})..."
docker run -d --name "${ID}-ha" --network "$NET" \
  -p "${HA_PORT}:8123" \
  -v "$STATE/ha:/config" \
  "$HA_IMAGE" >/dev/null

wait_http "http://localhost:${IFX_PORT}/health" 60
wait_http "http://localhost:${GF_PORT}/api/health" 60
log "Waiting for Home Assistant onboarding API (~20-40s on first boot)..."
wait_http "${HA_URL}/api/onboarding" 120

HAPY=(python3 stack/scripts/e2e_ha.py)
TOKEN="$("${HAPY[@]}" onboard "$HA_URL")"

log "Waiting for HA to seed kittysense defaults..."
"${HAPY[@]}" wait "$HA_URL" "$TOKEN" input_number.kittysense_bed1_t_on 27.0 90 >/dev/null

log "Connecting Home Assistant -> InfluxDB v2..."
"${HAPY[@]}" influx-flow "$HA_URL" "$TOKEN" http://influxdb:8086 kittysense kittysense "$IFX_TOKEN" >/dev/null

call() { "${HAPY[@]}" call "$HA_URL" "$TOKEN" "$1" "$2"; }

# Seed an initial 'vacant' (0) point so Grafana's occupancy timeline & visits
# panel count the very first cat arrival cleanly.
call input_boolean.turn_on '{"entity_id":"input_boolean.kittysense_bed1_occupied_latch"}'
sleep 1
call input_boolean.turn_off '{"entity_id":"input_boolean.kittysense_bed1_occupied_latch"}'

log "Applying demo timings (hold=${HOLD_S}s, rate=1s, mode=verbose, avg_n=1)..."
call input_number.set_value "{\"entity_id\":\"input_number.kittysense_bed1_hold_on_s\",\"value\":${HOLD_S}}"
call input_number.set_value "{\"entity_id\":\"input_number.kittysense_bed1_hold_off_s\",\"value\":${HOLD_S}}"
call input_number.set_value '{"entity_id":"input_number.kittysense_bed1_avg_n","value":1}'
call input_select.select_option '{"entity_id":"input_select.kittysense_bed1_rate","option":"1"}'
call input_select.select_option '{"entity_id":"input_select.kittysense_bed1_mode","option":"verbose"}'

cat <<EOF

====================================================================
kittysense Wokwi demo stack is READY!

  Grafana (live, no login):
    ${GRAFANA_URL}

  Home Assistant (optional, login e2e / e2e-not-secret-pw):
    ${HA_URL}

  Wokwi MQTT Bridge:
    ${BRIDGE_HOST}:${BRIDGE_PORT} (${DEMO_PREFIX}/bed1/...) <-> local kittysense/bed1/...

  Demo thresholds:
    T_on = 27.0 C (hold ${HOLD_S}s) -> occupied + Pico W LED ON
    T_off = 25.5 C (hold ${HOLD_S}s) -> vacant  + Pico W LED OFF

  Stop with: make demo-down
====================================================================
EOF
