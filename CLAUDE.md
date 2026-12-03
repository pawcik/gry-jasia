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

Do not use this script for a real deploy until DevOps has mounted `/srv/caddy/sites` into the caddy container and the main Caddyfile imports that directory. Until then a site-file write and `caddy reload` do not change the live sites: the main file still holds the blocks itself, and the container cannot see `sites/`. The script says so. It never recreates the caddy container.

Transition, in order: merge the script first. Then DevOps fills `/srv/caddy/sites/` with the game blocks while the main Caddyfile still contains those blocks and has no `import`. Then, in one step, DevOps adds the import, mounts `/srv/caddy/sites` at `/etc/caddy/sites` (read-only), publishes the OwnTracks port, and sets the caddy label `gry.uruchomienie` to the same hash as `tekst_caddy`. Only after that mount and import are in place is a real deploy safe.

`wszystko` is not one cut-over: each game is switched as the script reaches it. If a game container fails to start, later games are left as they were. If the run gets to the checks and HTTP is not 200, or a game container's memory limit does not match, the files and site files changed in that run are put back. The caddy container is not.

Memory limits live only in `wdrozenie/limity.conf`. The second number is Docker's `--memory-swap` (RAM plus swap, not swap alone):

- `statki` 96m / 192m
- `caddy` 128m / 256m
- `podglad-statki` 64m / 128m
- `DOMYSLNY` 64m / 128m for a new game that has no own line

Do not invent a different number for a container that already has a line. A new game needs a `case` in `wdroz.sh` (source folder, `/srv/<gra>`, and, if it has a process, image `node:22-alpine`). Static games are files behind Caddy and do not get their own container.

The server name, domain, LAN address and public ports stay out of git (`mise.local.toml` and `wdrozenie/serwer.local.env` are untracked). The script reads `SERWER`, `DOMENA`, `LAN_IP`, `PORT_PUBLICZNY` (same number as `PORT_STATKI`), `PORT_SUDOKU`, `PORT_START`, `PORT_PODGLAD` and optional `PORT_OWNTRACKS` from the environment, then from `serwer.local.env`, then from `mise.local.toml` at the repo root and in `statki/`, `sudoku/` and `start/`. It does not print those values while it runs. `PORT_OWNTRACKS` is the extra published port for OwnTracks. Leave it empty to skip that check and the caddy label comparison; the script then says the port is unknown and does not treat the skip as an error. `wdrozenie/serwer.env.przyklad` shows only a documentation address (`192.0.2.10`) and leaves `PORT_PODGLAD` and `PORT_OWNTRACKS` empty. The dry test sets `WDROZ_KONFIG` to its own file; while that variable is set the script does not read `serwer.local.env` or any `mise.local.toml`. A real deploy leaves `WDROZ_KONFIG` empty, so those files are still read.

What the script keeps the same: Docker network `gry`, `--restart unless-stopped`, `node:22-alpine` for a game process, read-only `/srv/statki:/app:ro` for Statki and `/srv/podglad/statki:/app:ro` for the preview. The caddy container (image, memory, published ports, mounts, and the main `/srv/caddy/Caddyfile`) belongs to DevOps. This script never writes, assembles, or restores that file, and no path recreates or rolls the container back (`docker run` / `docker rm` of caddy), including rollback. It only `docker inspect`s caddy (read-only) and, after a site file change, `docker exec caddy caddy reload --config /etc/caddy/Caddyfile`. The `caddy` line in `limity.conf` stays so `--limity caddy` still prints it; the script does not apply it. Statki listens inside the network on 8081 and publishes nothing. `podglad-statki` is the preview container, internal port 8090, same read-only flags as Statki. Its files already live in `/srv/podglad/statki`. The script never writes that directory, not even for `wszystko` or `podglad-statki`; it only adjusts that container's run config and memory, and writes `/srv/caddy/sites/40-podglad-statki.caddy`. A target `caddy` writes no site file and does not recreate the container; it only runs the read-only check. The script does not upgrade Docker and does not touch other containers on the server.

Files: a tar of the game folder without `.git`, `.DS_Store`, `.claude`, `wdrozenie`, `CLAUDE.local.md`, `mise.local.toml`, other `*.local.*`, keys, `.env`, `test.js` and `testy.js`. On the server, `tar -xzf --no-same-owner` unpacks them, `chmod -R u=rwX,go=rX` makes them readable, and `chown` keeps the owner the destination directory already has (`--reference`, or `stat -c %u:%g` when that flag is missing). A new directory is owned by the user who runs the script. Before that it copies the old tree to `/srv/<gra>.bak-wdroz-<czas>`. A changed site file is copied to `/srv/caddy/sites/<plik>.bak-wdroz-<czas>` (for example `10-statki.caddy.bak-wdroz-<czas>`). After a successful deploy it keeps the three newest of each of those names and deletes older ones; a backup whose name does not contain `.bak-wdroz-` is left alone, and so is every file in `sites/` this script does not own, including `90-owntracks.caddy`. Old `/srv/caddy.bak-wdroz-<czas>` directories from the previous single-file layout are still pruned; they are not used to restore the main Caddyfile. If `/srv/caddy/sites` does not exist yet, the script creates that directory and still does not touch the main file. Sudoku still gets its version stamp from `node wstaw-wersje.js` in a temporary copy, so git stays on `dev`. The start page's `porty.js` is written from `PORT_STATKI` and `PORT_SUDOKU`. Each deployed game's block is written with global options removed (`bez_opcji_globalnych`) to its own file: `10-statki.caddy`, `20-sudoku.caddy`, `30-start.caddy`, or `40-podglad-statki.caddy`. `wszystko` writes those four. One game writes only its own. The `{ }` block at the top of `statki/wdrozenie/Caddyfile` must not land in `10-statki.caddy`.

Safe to run again: a game container is recreated only when its image, run config (memory, ports, env, mounts, command) or, for a Node game, `serwer.js` / `zasady.js` changed. The config hash is the label `gry.uruchomienie`. Static files update in place and do not recreate a container. `tekst_caddy` (and the same facts in `lista_argumentow_caddy`) describe the expected caddy run, including the read-only mount `/srv/caddy/sites:/etc/caddy/sites` and, when `PORT_OWNTRACKS` is set, that published port. The script hashes that description and compares it to the live label. It also reads mounts and published ports with `docker inspect`. If the sites mount is missing, or the OwnTracks port is known but not published, it prints a clear message and does not recreate the container. A site file that changed is followed only by `caddy reload`.

If a recreated game container does not stay running, a chosen site does not answer HTTP 200, or that game container's memory limit does not match, the script deletes the new game container, starts the previous one again, puts the game files back from the `.bak-wdroz-<czas>` copy, restores only the site files this run changed, reloads caddy, and exits with an error. It does not restore the main Caddyfile and does not recreate caddy. A failed reload restores those site files and reloads again.

After a real deploy the script asks each chosen site for HTTP 200. The request goes to `LAN_IP` with the domain as the Host header and as TLS SNI, because public DNS may not resolve from the machine you deploy from. It also checks `docker inspect` `HostConfig.Memory` and `MemorySwap` for every game container this run manages (not caddy). `sh wdrozenie/test-suchy.sh` checks the plan, a fake deploy and a rollback without the server.

`ssh` gets exactly one remote command. OpenSSH joins every argument after the host with a space and the login shell on the server parses that string again, so separate arguments lose their quotes (`sh -c mkdir` then has no operand). `zacytuj` wraps each piece in single quotes and turns a `'` inside a piece into `'\''`. Paths may contain spaces. There is no `scp`. A tar archive rides on that same ssh stdin (`cat > plik`), and `docker run` receives its arguments one by one through the same quoted command. The fake `ssh` in the dry test joins arguments the same way.

## Code conventions

- Names of variables and functions in Polish without diacritics (`bohater`, `szybkosc`, `nowyWrog`), so Jaś can read them.
- Comments in Polish, short, explaining *what* a part does in kid language.
- Prefer simple, readable code over clever code. Avoid classes, arrow-function chains and abstractions he can't follow.
- Things Jaś may want to change by hand (maps, speeds, colours, names) sit at the top of a file as named constants.
- When `game.js` grows large, split it into a few files by topic, loaded with separate `<script>` tags in order.
- Keep the game's `CLAUDE.md` current: after adding a feature, update its description of the game and code.
