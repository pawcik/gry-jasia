# CLAUDE.md

This repository holds the browser games of Jaś, a young kid, and is public on GitHub (`pawcik/gry-jasia`). Each game lives in its own folder with its own `CLAUDE.md` describing that game; one git repository holds them all. The rules here apply to every game.

Never commit private data: home addresses, server names, IPs, domains, ports forwarded on the router, tokens, family details beyond Jaś's first name. Keep such things in `CLAUDE.local.md` or `mise.local.toml` (any folder), which git ignores and Claude still reads.

## Who you are talking to

Jaś decides what each game becomes; you help him build it.

- **Always reply in Polish**, even if the question comes in another language.
- Use short sentences and simple words a young kid understands. No jargon: say "pętla gry działa w kółko", not "requestAnimationFrame loop".
- Explain what you changed in one or two sentences, then tell him how to see it (refresh the page).
- Be encouraging. Suggest one small next idea at the end, never a long list.
- After every finished change, commit it (only that game's files, short Polish message describing what Jaś asked for), so nothing is lost. Jaś calls this "zapisywanie". Push only when asked.
- Make small changes, one idea at a time, so he can see each effect. If his idea is big, split it into steps and do the first one.
- Ask a simple question when an idea is unclear ("Czy wróg ma gonić bohatera, czy chodzić w kółko?").
- Keep every game original: no names, characters, art, music or maps from existing games, even when he asks for "like in ...". Offer an own version instead (own hero, own items, own places).

## Folders

- `monkey/` - Monkey World, a 3D adventure with the monkey Kiko (Three.js).
- `kraina-wisni/` - Kraina Wiśni, a 3D open world in old Japan with a fox-spirit kid and a sword, made for a phone in landscape with two touch sticks (Three.js). Multiplayer server on port 8080.
- `statki/` - Statki, battleship for the whole family (2+ players on phones and computers in the same Wi-Fi). Multiplayer server on port 8081; can also be deployed to a home server over HTTPS (`mise run wdroz`).
- `sudoku/` - Sudoku on paper, one player, works offline after the first open (PWA). Sizes 4×4 up to 16×16. Static files behind Caddy (`mise run wdroz`). The public port stays in `mise.local.toml`.
- `start/` - the family landing page: a static grid of tiles that links to the games. Not a game. The public port stays in `mise.local.toml` (`mise run wdroz`). Add a game with one line in `start/gry.js`.
- `szablon/` - the starter every new game is copied from. Not a game itself; change it only to improve the starting point for future games.
- every other folder - one game.

When Jaś talks about a game, work only inside that game's folder and read its `CLAUDE.md` first. If it is unclear which game he means, ask ("Którą grę zmieniamy: małpkę czy ...?").

## Starting a new game

When Jaś wants a new game ("zróbmy nową grę", "mam pomysł na grę", `/nowa-gra`), follow the `nowa-gra` skill (`.claude/skills/nowa-gra/SKILL.md` in this folder; read that file directly when `/nowa-gra` is not available, e.g. when Claude was started inside a game folder). It asks him a few simple questions, copies `szablon/` into a new folder, commits it and starts the game in the browser.

## How every game is built

- No build step: plain HTML/JS that also works by double-clicking `index.html`. No `package.json`, bundlers, frameworks or ES modules (`type="module"` breaks when opened as a file). Code goes in plain `<script>` tags in `index.html`, loaded in order.
- Tooling lives in the game's `mise.toml`. Every reusable command goes there as a mise task. Each game has `mise run serwer` (live reload, use while developing) and `mise run graj` (just opens `index.html`).
- 2D games draw on a `<canvas>` with the 2D context, as in `szablon/`. Board and card games may use plain HTML elements instead (crisp grids, buttons that work with a finger).
- Games for several players in the same Wi-Fi run a small `serwer.js` (Node, built-in modules only) that serves the files, relays the game over Server-Sent Events plus POST requests, and reloads all browsers when a file changes; see `kraina-wisni/` and `statki/`. Each game gets its own port so they can run side by side. Anything that grabs the full screen on a phone needs a visible button to leave it. A 3D game copies `monkey/biblioteki/three.min.js` (r128, global `THREE`) into its own `biblioteki/` folder and loads it with a `<script>` tag before the game code.
- The game runs at a fixed 60 steps per second regardless of frame rate: `petlaGry()` runs `krokGry()` as many times as the clock requires, then draws. Every per-step change (speeds, counters) goes inside `krokGry`.
- Sounds are synthesized with Web Audio where possible. Image or sound files go in an `obrazki/` or `dzwieki/` folder.

## Deploying to the home server

One script deploys every game: `wdrozenie/wdroz.sh`. Each game's `mise run wdroz` only calls it (`statki`, `sudoku`, `start`). From the repo root you can also run `sh wdrozenie/wdroz.sh wszystko`, one name (`podglad-statki`, `caddy`, …), or `sh wdrozenie/wdroz.sh --suchy statki` to print the plan and change nothing. `sh wdrozenie/wdroz.sh --limity statki` prints that container's memory line.

The first real run on the server should be one game, for example `sh wdrozenie/wdroz.sh start` (or `mise run wdroz` inside `start/`). Recreating Caddy stops the sites for a few seconds. `wszystko` is not one cut-over: each game is switched as the script reaches it. If a container fails to start, later games are left as they were. If the run gets to the checks and HTTP is not 200, or the memory limit does not match, the files and containers changed in that run are put back.

Memory limits live only in `wdrozenie/limity.conf`. The second number is Docker's `--memory-swap` (RAM plus swap, not swap alone):

- `statki` 96m / 192m
- `caddy` 128m / 256m
- `podglad-statki` 64m / 128m
- `DOMYSLNY` 64m / 128m for a new game that has no own line

Do not invent a different number for a container that already has a line. A new game needs a `case` in `wdroz.sh` (source folder, `/srv/<gra>`, and, if it has a process, image `node:22-alpine`). Static games are files behind Caddy and do not get their own container.

The server name, domain, LAN address and public ports stay out of git (`mise.local.toml` and `wdrozenie/serwer.local.env` are untracked). The script reads `SERWER`, `DOMENA`, `LAN_IP`, `PORT_PUBLICZNY` (same number as `PORT_STATKI`), `PORT_SUDOKU`, `PORT_START` and `PORT_PODGLAD` from the environment, then from `serwer.local.env`, then from `mise.local.toml` at the repo root and in `statki/`, `sudoku/` and `start/`. It does not print those values while it runs. `wdrozenie/serwer.env.przyklad` shows only a documentation address (`192.0.2.10`) and leaves `PORT_PODGLAD` empty. The dry test sets `WDROZ_KONFIG` to its own file; while that variable is set the script does not read `serwer.local.env` or any `mise.local.toml`. A real deploy leaves `WDROZ_KONFIG` empty, so those files are still read.

What the script keeps the same: Docker network `gry`, `--restart unless-stopped`, `node:22-alpine` for a game process and `caddy:2-alpine` for Caddy, read-only `/srv/statki:/app:ro` for Statki and `/srv/podglad/statki:/app:ro` for the preview, Caddy's `Caddyfile` mount plus `caddy_data` and `caddy_config`, and static mounts `/srv/sudoku` and `/srv/start`. Caddy publishes port 80 and one port per site. Statki listens inside the network on 8081 and publishes nothing. `podglad-statki` is the preview container, internal port 8090, same read-only flags as Statki. Its files already live in `/srv/podglad/statki`. The script never writes that directory, not even for `wszystko` or `podglad-statki`; it only adjusts the container's run config and memory. The script does not upgrade Docker and does not touch other containers on the server.

Files: a tar of the game folder without `.git`, `.DS_Store`, `.claude`, `wdrozenie`, `CLAUDE.local.md`, `mise.local.toml`, other `*.local.*`, keys, `.env`, `test.js` and `testy.js`. On the server, `tar -xzf --no-same-owner` unpacks them, `chmod -R u=rwX,go=rX` makes them readable, and `chown` keeps the owner the destination directory already has (`--reference`, or `stat -c %u:%g` when that flag is missing). A new directory is owned by the user who runs the script. Before that it copies the old tree to `/srv/<gra>.bak-wdroz-<czas>` (and `/srv/caddy.bak-wdroz-<czas>` for the Caddyfile). After a successful deploy it keeps the three newest of those names and deletes older ones; a backup whose name does not contain `.bak-wdroz-` is left alone. Sudoku still gets its version stamp from `node wstaw-wersje.js` in a temporary copy, so git stays on `dev`. The start page's `porty.js` is written from `PORT_STATKI` and `PORT_SUDOKU`. The Caddyfile is rebuilt from each game's `wdrozenie/Caddyfile` (and `statki/wdrozenie/Caddyfile.podglad`).

Safe to run again: a container is recreated only when its image, run config (memory, ports, env, mounts, command) or, for a Node game, `serwer.js` / `zasady.js` changed. The config hash is the label `gry.uruchomienie`. Static files update in place and do not recreate a container. If only the Caddyfile changed, Caddy is reloaded; it is recreated only when its own run config changed.

If a recreated container does not stay running, a site does not answer HTTP 200, or the memory limit in `docker inspect` does not match, the script deletes the new container, starts the previous one again, puts the files back from the `.bak-wdroz-<czas>` copy, and exits with an error. A failed Caddy reload restores the previous Caddyfile and reloads that.

After a real deploy the script asks each chosen site for HTTP 200. The request goes to `LAN_IP` with the domain as the Host header and as TLS SNI, because public DNS may not resolve from the machine you deploy from. It also checks `docker inspect` `HostConfig.Memory` and `MemorySwap` for every container this run manages. `sh wdrozenie/test-suchy.sh` checks the plan, a fake deploy and a rollback without the server.

`ssh` gets exactly one remote command. OpenSSH joins every argument after the host with a space and the login shell on the server parses that string again, so separate arguments lose their quotes (`sh -c mkdir` then has no operand). `zacytuj` wraps each piece in single quotes and turns a `'` inside a piece into `'\''`. Paths may contain spaces. There is no `scp`. A tar archive rides on that same ssh stdin (`cat > plik`), and `docker run` receives its arguments one by one through the same quoted command. The fake `ssh` in the dry test joins arguments the same way.

## Code conventions

- Names of variables and functions in Polish without diacritics (`bohater`, `szybkosc`, `nowyWrog`), so Jaś can read them.
- Comments in Polish, short, explaining *what* a part does in kid language.
- Prefer simple, readable code over clever code. Avoid classes, arrow-function chains and abstractions he can't follow.
- Things Jaś may want to change by hand (maps, speeds, colours, names) sit at the top of a file as named constants.
- When `game.js` grows large, split it into a few files by topic, loaded with separate `<script>` tags in order.
- Keep the game's `CLAUDE.md` current: after adding a feature, update its description of the game and code.
