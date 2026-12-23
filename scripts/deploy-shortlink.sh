#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

export KUBECONFIG="$HOME/.kube/homelab.yaml"
K8S_DEMO="${K8S_DEMO:-../k8s-demo}"

helm repo add cnpg https://cloudnative-pg.github.io/charts --force-update
helm upgrade --install cnpg cnpg/cloudnative-pg --version 0.30.0 \
  -n cnpg-system --create-namespace -f k8s/cnpg-values.yaml --wait

# Job нельзя изменить на месте, поэтому перед обновлением удаляем старый
kubectl -n shortlink delete job shortlink-migrate --ignore-not-found

helm upgrade --install shortlink "$K8S_DEMO/charts/shortlink" \
  -n shortlink --create-namespace \
  -f "$K8S_DEMO/releases/shortlink.yaml" \
  --set route.enabled=false \
  --set monitoring.enabled=false \
  --set baseUrl=http://10.17.3.11 \
  --set database.instances=2

kubectl apply -f k8s/ingress.yaml
kubectl apply -f k8s/traefik.yaml
kubectl -n shortlink rollout status deployment/shortlink --timeout=600s