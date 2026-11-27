#!/usr/bin/env bash
# Uso:  ./barrido.sh clock 10 5 4 3     -> barre CLOCK_PERIOD (ns)
#       ./barrido.sh util  60 75 90     -> barre FP_CORE_UTIL (%)
# Always starts from the baseline config.json.
docker info > /dev/null 2>&1 || { echo "ERROR: esta terminal no tiene acceso a Docker. Corré: newgrp docker  (y después cd ~/rtl2gds/spi_master)"; exit 1; }
MODO=$1; shift
for V in "$@"; do
  if [ "$MODO" = "clock" ]; then
    TAG="clk_${V}ns"
    OVR=(-c CLOCK_PERIOD=$V)
  else
    TAG="util_${V}"
    DENS=$(( V + 10 > 99 ? 99 : V + 10 ))
    OVR=(-c FP_CORE_UTIL=$V -c PL_TARGET_DENSITY_PCT=$DENS)
  fi
  echo "=== Corriendo $TAG ==="
  docker run --rm -v librelane-pdk:/pdk -v "$PWD":/design -w /design \
    ghcr.io/librelane/librelane:3.0.17 \
    librelane --pdk-root /pdk --run-tag "$TAG" --overwrite --condensed \
      "${OVR[@]}" config.json > "log_${TAG}.txt" 2>&1 \
    ; if [ -f "runs/$TAG/final/metrics.json" ]; then echo "    terminó (con o sin violaciones: mirá ./resumen.sh)"; else echo "    FALLÓ de verdad: grep -E 'ERROR|\\[E\\]' log_${TAG}.txt"; fi
done
