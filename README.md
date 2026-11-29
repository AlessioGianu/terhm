# terhm

A terminal that works as usual until you press **Ctrl+G**: describe what you want to do in plain language and a model proposes the command, based on the current directory, the project in it (make, docker, npm, python, ROS 2…), git, the tools you have installed and recent commands.

- **Online**: [Gemini](https://ai.google.dev/) (`gemini-3.5-flash-lite` by default) with your API key.
- **Offline backup** (optional): [nl2sh-1.5b](https://huggingface.co/ThorOdinson246/nl2sh-1.5b-Q4_K_M) (Q4 GGUF, CPU only, ~1 GB download, ~1.5 GB of RAM) on a local llama-server. It answers when Gemini cannot be reached (no internet, quota exceeded, key rejected…).

While it waits, terhm shows which one is answering: `terhm: thinking… [online · gemini-3.5-flash-lite]`, `[offline · nl2sh-1.5b — Gemini: not reachable]`, or over SSH `[online · gemini-3.5-flash-lite, via your machine]`.

```
$ find files bigger than 100MB      ← type, then press Ctrl+G
terhm: thinking… [online · gemini-3.5-flash-lite]
$ find . -type f -size +100M -exec ls -lh {} +      ← the line becomes the command
```

The command lands on your command line: **it is never run by itself**, you press Enter.

It also helps when you're fixing or configuring the system itself. It knows how this machine is managed (systemd, failed services, apt/dnf/pacman + snap/flatpak, NetworkManager or netplan, ufw/firewalld/nft, full disks). It reads the logs and errors you pipe into it, and it explains a command before you run it:

```
$ journalctl -u nginx -b --no-pager | terhm explain
nginx cannot start: port 80 is already in use ("bind() to 0.0.0.0:80 failed (98: Address already in use)").
Another web server (apache2?) is probably listening on it.
$ sudo ss -ltnp 'sport = :80'

$ make 2>&1 | terhm ask "fix it"        ← proposes a command that addresses the error
$ sudo sed -i 's/x/y/' /etc/ssh/sshd_config   ← press Alt+E: what it does and the risks, before Enter
```

### Multi-step plans

There is only one key: **Ctrl+G**. If the task fits in one command, you get that command. If it really needs several (set up a service, a dev environment, install then configure, debug step by step), the model answers with a plan instead. terhm shows the plan and puts step 1 on the command line:

```
$ set up nginx and open it in the firewall      ← Ctrl+G
terhm plan: set up nginx and open it in the firewall
 › 1. Install nginx
      $ sudo apt-get install -y nginx
   2. Allow HTTP in the firewall
      $ sudo ufw allow 'Nginx HTTP'
   3. Check the configuration and start nginx
      $ sudo nginx -t && sudo systemctl enable --now nginx
   4. Verify that it answers
      $ curl -sI http://localhost | head -n1
$ sudo apt-get install -y nginx                 ← press Enter when you're happy with it
```

Every step still runs only when you press Enter. After each step terhm checks the result (the exit code). When a step succeeds, the next one appears on the line by itself. When a step fails, a fix appears, the same way as for a single command. Once the fix works, the plan carries on. terhm doesn't read the output of the commands you run; for that, pipe it: `COMMAND 2>&1 | terhm explain`.

| In a plan | Result |
|---|---|
| `Enter` on the step | Runs it; the next step appears when it succeeds |
| Edit the step, then `Enter` | Still counts as that step (if it runs the same program) |
| `Ctrl+G` on the step | An alternative for that step |
| Run something else | Pauses the plan; `Ctrl+G` on an empty line shows the plan (✓ done, › current) and puts the current step back |
| A new request with `Ctrl+G` | Ends the plan |

Plans need Gemini (the small offline model always gives one command); turn them off with `TERHM_AUTO_PLAN=0`. `terhm plan "task"` prints a plan without the shell, even for a small task. It also takes piped output: `apt-get install foo 2>&1 | terhm plan "fix this"`. Plans have 2 to 10 steps (`TERHM_PLAN_MAX`). Each step is checked the same way as a single command: the syntax is checked, and programs must be installed unless an earlier step installs something. If the check fails, the model is asked for the plan again. Over `terhm ssh` it works the same.

## Installation

```bash
git clone https://github.com/YOUR-USER/terhm && cd terhm
./install.sh
```

The installer asks two things:

1. **Your Gemini API key** (create one for free at <https://aistudio.google.com/apikey>). It is checked right away and saved in `~/.config/terhm/gemini.key`, readable only by you. Leave it empty to use only the offline model.
2. **Whether to install the offline backup model** nl2sh-1.5b. If yes, it downloads `llama-server` (llama.cpp) and the model (checksum verified), installs a **systemd user service** that starts at boot (with `loginctl enable-linger`).

Then it adds the plugin to bash, zsh and fish (asking first). Rerun `./install.sh` to change the key or add/remove the offline model.

Requirements: Linux (x86_64 or arm64), `curl`, `jq`, `tar`; for the offline model also `systemd` and ~1.5 GB of free RAM; for `terhm ssh` also `python3`.

Useful options: `--yes`, `--gemini-key KEY` (or `GEMINI_API_KEY=... ./install.sh --yes`), `--no-gemini`, `--offline` / `--no-offline`, `--model-file ./file.gguf`, `--update-llama`, `--llama-server /path`, `--no-service`, `--no-shell-rc`. Another Gemini model: `TERHM_GEMINI_MODEL=... ./install.sh`.

## Usage

| Action | Result |
|---|---|
| Type a request + `Ctrl+G` | The line becomes the proposed command |
| `Ctrl+G` on an empty line | `terhm ›` appears: type the request and press Enter |
| `Ctrl+G` on the command just proposed | `terhm ›` appears: a new request, or empty Enter for an alternative |
| `Ctrl+G` on an empty line after an error, then empty Enter | Proposes a fix for the last failed command |
| Run a proposed command and it **fails** | The fix appears by itself on the next line (up to 3 times in a row) |
| Type a bigger task + `Ctrl+G` | A step-by-step plan, one step at a time on the line (see above) |
| `Alt+E` (`Alt+G` in fish) on a command | Explains what it does and its risks above the prompt; the line stays as it is |
| `COMMAND 2>&1 \| terhm explain` | Diagnoses the error or log and ends with a suggested command (`$ ...`) |
| `COMMAND 2>&1 \| terhm ask "request"` | Proposes a command that uses that output (e.g. `journalctl -u x -b \| terhm ask "fix it"`) |
| `Ctrl+C` or `Esc` at `terhm ›` | Cancel |
| Undo | Your shell's undo (`Ctrl+_` in zsh/bash, `Ctrl+Z` in fish) |

The `terhm ›` prompt is bash-only for now; in zsh and fish `Ctrl+G` on an empty line fixes the last failed command, and on the proposed command it immediately generates an alternative.

**Automatic retry**: if you press Enter on a command proposed by terhm and it ends with an error (non-zero exit code, Ctrl+C excluded), terhm sends the original request, the command and the exit code to the model, and puts the fix on the next prompt's command line. The fix is never run by itself either. Turn it off with `TERHM_AUTOFIX=0`; `TERHM_AUTOFIX_MAX` limits attempts in a row. In bash the line is filled in through the terminal's reply to a status request (`ESC [5n`), which all common terminals support; if yours does not reply, press `Ctrl+G` on an empty line to insert it.

If the command looks dangerous, a warning is shown. That covers `rm -rf`, `sudo`, `dd`, `mkfs` and `curl | sh`. It also covers system changes that are easy to get wrong: `>` overwriting a file in `/etc` or a shell rc file, `usermod -G` without `-a` (it replaces all your groups, `sudo` included), flushing the firewall, stopping `sshd` or the network, and deleting users.

**Piped output**: when something is piped into `terhm ask` or `terhm explain`, only the last `TERHM_INPUT_LINES` lines (default 80, at most `TERHM_INPUT_CHARS`=6000 characters) are sent. Colors are removed, and anything that looks like a secret is replaced with `[redacted]`: `password=`, `token:`, `api_key`, `Authorization:` headers, Google/AWS/GitHub/GitLab/Slack/OpenAI-style keys, passwords in URLs, private key blocks. Redaction is best effort, so don't pipe files full of secrets.

Forgot a shortcut? `terhm keys` prints them for your shell (`terhm keys fish` for another one), and `terhm help` shows them after the commands.

Commands: `terhm ask "..."`, `terhm plan "task"`, `terhm keys`, `terhm explain "command"` (or piped output), `terhm fix --status N -- "command"`, `terhm context` (shows what is sent to the model from the current directory), `terhm doctor` (checks the key, Gemini and the offline model), `terhm status`, `terhm mode` (which model will answer), `terhm ssh host` (see below).

## Over SSH

```bash
terhm ssh user@server          # same arguments as ssh
```

Opens a normal SSH session with Ctrl+G (plans included) and Alt+E working on the remote host. The models are used from **your** machine: terhm starts a small local proxy for the session (needs `python3` locally) and a reverse tunnel (`ssh -R`) to it, and sends a small bundle (the `terhm` script, the prompt and the shell plugins) inside the ssh command. It is unpacked in `~/.cache/terhm/ssh/` on the remote, and your usual login shell (bash, zsh or fish) starts with your own config plus the plugin. Nothing is installed on the remote, no model is downloaded there and **your Gemini API key never leaves your machine**; the context (directory, project, installed tools) is the remote's. Gemini → offline fallback works the same way.

- The remote needs only `bash` and `curl` (no `jq`), and must allow port forwarding (`AllowTcpForwarding`, on by default). If something is missing, you get a normal shell and a message saying why.
- With a remote command (`terhm ssh host uptime`) or `-N`/`-T`/`-W`, it is just `ssh`.
- To always use it: `alias ssh='terhm ssh'`.
- It nests: `terhm ssh` from inside a `terhm ssh` session forwards the tunnel one more hop.

## Configuration

`~/.config/terhm/config` (see `config/terhm.conf`): mode (`TERHM_MODE=auto|online|offline`), Gemini model and timeout (`TERHM_GEMINI_MODEL`, `TERHM_GEMINI_TIMEOUT`, default 15 s before falling back), offline model port, timeout and sampling, number of context files, retries, regex of dangerous commands. To change the hotkey set `TERHM_KEY` before the plugin's `source` (zsh `'^X'`, bash `'\C-x'`, fish `\cx`); for the explain key `TERHM_EXPLAIN_KEY` (default zsh `'^[e'`, bash `'\ee'`, fish `\eg`).

## How it works

```
Ctrl+G → shell plugin → terhm ask → Gemini (OpenAI-compatible API) ──fails?──▶ llama-server 127.0.0.1:11500 (nl2sh-1.5b) → command in the buffer
```

- System prompt in `prompts/system.txt` (OS, shell and how to use the context). It includes rules for system configuration: use drop-in files (`/etc/sysctl.d/`, `sshd_config.d/`, `systemctl edit`), back up a file in `/etc` before `sed -i`, write root files with `sudo tee`, append to rc files with `>>`, `usermod -aG`, validate configs (`nginx -t`, `sshd -t`) before reloading, and make changes that survive a reboot. Plans use `prompts/plan.txt` (non-interactive commands that work in a fresh shell, a check or backup first, a verification step last). Explanations use `prompts/explain.txt` (at most 10 lines, in the language of the request, with the suggested command last). The offline nl2sh model is trained for commands, so its explanations and plans are much weaker than Gemini's. Gemini answers with minimal reasoning (`reasoning_effort: minimal`) and reasons a little more (`low`) for the alternative, the fix of a failed command and a command that fails the checks. The offline model uses the nl2sh model card's settings (temperature 0, `top_k` 40, `top_p` 0.9, one line). The API key is sent in a header read from a pipe, so it never shows up in the process list.
- Context sent (see it with `terhm context`):
  - directory, git branch and number of changed files, first 40 entries of the directory (directories first, then files, hidden ones last);
  - **project**, in the current directory and at the git root: make targets, docker compose services, Dockerfiles, npm/pnpm/yarn/bun scripts, python tool (pip, uv, poetry, pipenv) and virtualenv, cmake, cargo, go, maven, gradle, helm, terraform…;
  - **ROS 2**: the nearest colcon workspace (built or not, sourced or not), its packages with build type and executables (`console_scripts` of `ament_python` packages, `add_executable` of `ament_cmake` ones) and launch files;
  - **session**: active virtualenv/conda env, `ROS_DISTRO`, Wayland/X11, SSH, container, tmux, root;
  - **system**: init (systemd, openrc, runit), failed system and user units, package managers (apt, dnf, pacman, zypper, apk… and snap, flatpak, nix, brew), network stack (NetworkManager, netplan, systemd-networkd, ifupdown), firewall tools (ufw, firewall-cmd, nft, iptables), whether you can sudo, file systems at 90% or more;
  - **installed tools**: docker (and whether `docker compose` v2 is there and docker needs sudo), make, python, node, cargo, ros2, colcon, xclip/wl-copy, rg/fd…;
  - recent commands and exit code only when you ask to fix a failed command.

  Only file names and a few small build files (Makefile, package.json, compose file, package.xml, setup.py) are read; no other file contents and no environment variable values except the names above. `.env` files are never read. Turn parts off with `TERHM_PROJECT_CONTEXT=0`, `TERHM_SYSTEM_CONTEXT=0` and `TERHM_TOOLS_CONTEXT=0`.
- No hand-written rules for specific commands: everything that ends up on the line is decided by the model.
- **Check without running**: before proposing it, terhm checks the command's syntax (`bash -n`, `zsh -n` or `fish -n`) and that the programs it uses exist (including your shell's aliases and functions). If something is wrong, it sends the problem back to the model and retries (up to `TERHM_RETRIES`, default 2). Turn it off with `TERHM_CHECK=0`.
- Online mode sends the request and this context to Google (Gemini API); offline mode sends nothing out. The offline server and the ssh proxy listen on `127.0.0.1` only. No telemetry.

## A "pretty" terminal

`terminal/` has ready-made configs for **WezTerm** and **Kitty** (Catppuccin theme, JetBrains Mono). The plugin works in any terminal.

## Development

```bash
bash tests/run.sh          # tests with fake Gemini and llama servers, no model or key needed
python3 tests/pty_test.py  # interactive Ctrl+G tests in bash, zsh and fish (needs zsh and fish)
shellcheck -S warning bin/terhm install.sh shell/terhm.bash
```

## Limitations

Models make mistakes: always read the command before pressing Enter. The offline GGUF file is `nl2sh-1.5b-Q4_K_M.gguf` from `ThorOdinson246/nl2sh-1.5b-Q4_K_M`. If a name changes use `TERHM_MODEL_URL`.

License: MIT
