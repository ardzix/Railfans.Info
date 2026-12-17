#!/usr/bin/env bash
set -euo pipefail

image=$1
commit=$2
service=railfans_info
ca=arna-pg-vps-ca-20261215
ca_target=/run/secrets/arna_pg_vps_ca
runtime_env=/root/railfans_info/.env
required=(
    'POSTGRES_HOST=pg-prod.arnatech.internal'
    'POSTGRES_PORT=15432'
    'POSTGRES_DB=railfans_db'
    'POSTGRES_USER=arna_railfans_runtime'
    'PGHOSTADDR=172.18.0.1'
    'PGSSLMODE=verify-full'
    "PGSSLROOTCERT=$ca_target"
)

docker config inspect "$ca" >/dev/null
if docker service inspect "$service" >/dev/null 2>&1; then
    settings=$(docker service inspect "$service" --format '{{range .Spec.TaskTemplate.ContainerSpec.Env}}{{println .}}{{end}}' |
        grep -E '^(USE_POSTGRES|POSTGRES_(HOST|PORT|DB|USER)|PGHOSTADDR|PGSSLMODE|PGSSLROOTCERT)=')
    mounted_ca=$(docker service inspect "$service" --format '{{range .Spec.TaskTemplate.ContainerSpec.Configs}}{{if eq .File.Name "/run/secrets/arna_pg_vps_ca"}}{{println .ConfigName}}{{end}}{{end}}')
    test "$mounted_ca" = "$ca"
    existing=true
else
    test -s "$runtime_env"
    case "$(stat -c '%u:%a' "$runtime_env")" in 0:400|0:600) ;; *) exit 1;; esac
    settings=$(grep -E '^(USE_POSTGRES|POSTGRES_(HOST|PORT|DB|USER)|PGHOSTADDR|PGSSLMODE|PGSSLROOTCERT)=' "$runtime_env")
    grep -Eq '^POSTGRES_PASSWORD=.+$' "$runtime_env"
    existing=false
fi
for setting in "${required[@]}"; do
    test "$(grep "^${setting%%=*}=" <<< "$settings")" = "$setting"
done
grep -Eixq 'USE_POSTGRES=true' <<< "$settings"

docker pull "$image"
test "$(docker image inspect "$image" --format '{{index .Config.Labels "org.opencontainers.image.revision"}}')" = "$commit"
digest=$(docker image inspect "$image" --format '{{range .RepoDigests}}{{println .}}{{end}}' |
    grep -E '^ardzix/railfans_info@sha256:[0-9a-f]{64}$')
[[ "$digest" =~ ^ardzix/railfans_info@sha256:[0-9a-f]{64}$ ]]

if "$existing"; then
    docker service update --with-registry-auth --update-failure-action rollback --image "$digest" "$service"
else
    docker service create --name "$service" --replicas 2 --network production \
        --with-registry-auth --env-file "$runtime_env" \
        --config "source=$ca,target=$ca_target,mode=0444" "$digest"
fi
