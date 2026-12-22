# Matrix

Last checked: 2026-12-22

Synapse, the Matrix Authentication Service (MAS), Hookshot and Element Web run on the `matrix` VM.
The move from Synapse's own login to MAS is finished.

- `cimbulka.net` is the Matrix ID domain and can't change once the homeserver is in use.
  The homeserver is `https://matrix.cimbulka.net` and MAS is `https://mas.cimbulka.net`.
- Pocket ID is the only way to sign in. Password login and federation are off.
- `mas.providerId` in `modules/microvms/matrix.nix` is the last part of the callback URL
  registered in Pocket ID. Changing it breaks sign-in until the client is updated.
- MAS takes the Matrix username from Pocket ID's `preferred_username`. Hookshot's operator
  is `@matyas:cimbulka.net`.
- Synapse's database is in `/var/lib/matrix-postgres-mas`. MAS keeps its database and keys
  in `/var/lib/matrix-authentication`.
- The database from before MAS stays on the old server in `behemoth-matrix-postgres.img`.
  Nothing uses it and the new layout doesn't mount it.
- The services create their passwords and keys on first start. Synapse and MAS refuse to
  create a missing one again next to an existing database and ask for a backup instead.

Checks from a tailnet client (untested). Both commands should print `https://mas.cimbulka.net/`, with
or without the last slash:

```sh
curl -fsS https://matrix.cimbulka.net/_matrix/client/v1/auth_metadata | jq -r .issuer
curl -fsS https://mas.cimbulka.net/.well-known/openid-configuration | jq -r .issuer
```

If they don't, read `docker-mas`, `docker-mas-postgres`, `docker-synapse` and `mas-state` in
the `matrix` VM's journal, and don't delete state while debugging. Then sign in with Element Web and
Element X and check that both show the same account. Test QR sign-in and notifications on a
locked phone separately. QR sign-in doesn't verify the device for encryption.

Upstream: [Configure Synapse for MAS](https://element-hq.github.io/matrix-authentication-service/setup/homeserver.html).
