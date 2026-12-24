# kittysense
IoT cat-bed occupancy tracker for two beds (`bed1`, `bed2`; one Pico W each) (Pico W + BMP280 → MQTT → Home Assistant → InfluxDB Cloud → Grafana, Telegram).
Contract: [docs/CONTRACT.md](docs/CONTRACT.md). Tickets: [docs/tickets](docs/tickets).

| dir | what |
|---|---|
| firmware/ | Pico W C++ firmware (Pico SDK) |
| wokwi/ | Wokwi web simulator (Pico W + BMP280 custom chip) + live Grafana demo stack |
| simulator/ | Python Pico simulator (used by `eval/` and `make e2e`) |
| stack/ | local docker-compose (Mosquitto) for dev/eval |
| ha/ | Home Assistant packages (generated per bed from one template; live instance) |
| grafana/ | Grafana dashboards + datasource provisioning |
| eval/ | evaluation runner + analysis |

## Quick checks
```sh
make demo     # start Wokwi + HA + InfluxDB + Grafana live demo stack (see wokwi/README.md)
make demo-down
make test     # simulator + eval pytest, grafana unit tests (no docker)
make test-ha  # HA package: check_config + occupancy run (docker)
make e2e      # simulator -> mosquitto -> HA -> InfluxDB -> Grafana + eval, throwaway containers (docker, ~7 min)
```
