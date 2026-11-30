# Privileged half of osb-personal. No operator Teleport session is required.
if [[ $EUID != 0 || $# -lt 1 || $# -gt 2 || ! $1 =~ ^[a-z0-9][a-z0-9-]{0,62}$ || ! ${2:-none} =~ ^(none|[1-9][0-9]*[smh])$ ]]; then
  echo 'usage: osb-personal TASK [TIMEOUT|none]' >&2
  exit 2
fi

task=$1
ttl=${2:-none}
credentials=/run/credentials/@system
issuer() {
  curl --silent --show-error --fail --connect-timeout 4 --max-time 12 --noproxy '*' \
    --cacert "$credentials/sandbox-issuer-ca" --cert "$credentials/sandbox-runner-cert" \
    --key "$credentials/sandbox-runner-key" "$@"
}

image=$(cat /etc/opensandbox/personal-image)
result=$(osb sandbox create --image "$image" --metadata profile=personal --metadata "task=$task" \
  --entrypoint /bin/sleep --entrypoint infinity --timeout "$ttl" -o json)
id=$(jq -er '.id | select(test("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$"))' <<<"$result")
token=
keep=false
cleanup() {
  if [[ -n $token ]]; then
    printf '%s' "$token" | issuer --data-binary @- "$ISSUER_URL/revoke" >/dev/null ||
      echo 'Could not revoke join token early; it expires shortly.' >&2
  fi
  if [[ $keep == false ]]; then
    osb sandbox kill "$id" >&2 || printf 'Cleanup failed; run osb sandbox kill %s.\n' "$id" >&2
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
container="sandbox-$id"
node="sbx-$id"
dir=/run/sandbox-teleport

# Verify the selected container before giving it a root-only join credential.
inspect=$(docker inspect "$container")
jq -e --arg id "$id" --arg image "$image" '.[0] | .Config.Labels["opensandbox.io/id"] == $id and .Config.Image == $image and .Config.User == "1000:1000" and .HostConfig.Runtime == "kata" and .State.Running' <<<"$inspect" >/dev/null

join=$(issuer --request POST "$ISSUER_URL/token")
token=$(jq -er '.token | select(test("^[a-f0-9]{32,128}$"))' <<<"$join")
pins=$(jq -ec '.ca_pins | select(type == "array" and length > 0 and all(.[]; test("^sha256:[a-f0-9]{64}$")))' <<<"$join")
unset join

# No token in Docker environment, argv, workspace, or Nix store. The workload
# starts as UID 1000; only this enrollment step and the node agent run as root.
root_exec=(docker exec --user 0:0 --workdir / "$container")
"${root_exec[@]}" /bin/mkdir -m 0700 -p "$dir"
put_file() {
  docker exec -i --user 0:0 --workdir / "$container" /bin/sh -c 'umask 077; cat > "$1"' sh "$1"
}
printf '%s\n' "$token" | put_file "$dir/join-token"
jq -n --arg proxy "$TELEPORT_PROXY" --arg node "$node" --arg id "$id" --arg task "$task" --arg dir "$dir" --argjson pins "$pins" '{
  version: "v3",
  teleport: {
    nodename: $node, proxy_server: $proxy, ca_pin: $pins, data_dir: ($dir + "/data"),
    join_params: { method: "token", token_name: ($dir + "/join-token") }
  },
  auth_service: { enabled: false },
  proxy_service: { enabled: false },
  ssh_service: {
    enabled: true, listen_addr: "127.0.0.1:3022",
    labels: { type: "sandbox", profile: "personal", sandbox_id: $id, task: $task }
  }
}' | put_file "$dir/teleport.json"
docker exec --detach --user 0:0 --workdir / --env "HOME=$dir" "$container" \
  /bin/teleport start --config="$dir/teleport.json"
for ((attempt=0; attempt<15; attempt++)); do
  if issuer "$ISSUER_URL/nodes/$id" | jq -e '.registered == true' >/dev/null; then
    "${root_exec[@]}" /bin/rm -f "$dir/join-token"
    keep=true
    printf 'Sandbox: %s\nConnect: tsh ssh --no-forward-agent matyas@%s\n' "$id" "$node"
    exit 0
  fi
  sleep 2
done
printf 'Teleport node %s did not register; removing the sandbox.\n' "$node" >&2
exit 1
