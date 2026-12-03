"""Browz Forever Companion — client pont (PC -> bot Discord).

Lit deux sorties de l'addon BrowzForever :
  1. Logs\\WoWChatLog.txt : lignes « BRWZ1 » (passages au coffre, quasi en direct)
  2. WTF\\Account\\<compte>\\SavedVariables\\BrowzForever.lua : photo de la banque, journaux,
     boîte d'envoi (écrit au /reload, à la déconnexion ou en quittant le jeu)
et envoie le tout au bot. Python standard uniquement, rien à installer.

Lancement :  python browz_client.py            (normal)
             python browz_client.py --test     (affiche ce qui serait envoyé, sans rien envoyer)
             BrowzClient.exe                   (version sans Python, sans fenêtre, lancée avec Windows)
"""
import json
import os
import re
# Chargé dès le départ, pas au moment de s'en servir : l'exe (PyInstaller) lit ses modules dans son propre fichier.
# Après une mise à jour, ce fichier est déjà la nouvelle version ; charger un module à ce moment-là plantait
# (« Error -3 while decompressing data ») et le client ne se relançait pas.
import subprocess  # noqa: F401
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

APP_NAME = "Browz Forever Companion"
CLIENT_VERSION = 24                             # à publier sur GitHub avec l'étiquette « client-v24 »
UPDATE_URL = "https://api.github.com/repos/GuillaumeClerc/BrowzForever/releases?per_page=20"
# Clé publique de signature des versions (la clé privée reste chez Bellock, voir signer.py) : une mise à jour n'est
# installée que si BrowzClient.exe.sig correspond. RSA 3072, PKCS#1 v1.5, SHA-256.
UPDATE_KEY_N = int(
    "539d861e5dd0ad08911600a1bfd8a6490c1f06e6028a904bf6cfa4b3cf5a6549c66c0c8b0e6ceff1c17a3ae34a82fee67fc510162b63275812de34b74e136c9afdada0335d4084bf658571de22ceb7c5236f12d80cc281e42dd6ffd5c5d928d83dcc8ea1b2ad2960281b5b44e73a06b92c36514abdb6ee8098b63e3ee5ba027b1336f7caa2f3e91faf93630c98f37b4a76d9c44393646b5c839f994bb3a56c3fd3b56c85367fdfe2368814e403f379c1b1dcd9ad69c67930b62ffec4612054246a49621f8906c3f8afc8fc08078ec22c2f91d51d63dd2f2959e21418fc477662da919947e9fa01492266b654fdd1eae037550a0926655f577a58f6eec06254faf29916ecf55d5ca5cfce1d44954b8c0e294061f969516a599840f45f5291d33d4c2366f51996c2d0ad5ac3a6d24c10b9d8696037f84bb402a97935f48bd2798d63554b3981aa488f28c7fc3dca6d0397bfdf90f1f0bb188ac884cbb9e936001dc8325ac75efbd0c092a44ad1d146c32c347f9557beaca11585323a80f20905dd", 16)
UPDATE_KEY_E = 65537
# Adresse du bot publiée par Bellock (fichier signé avec la même clé) : si le bot change d'adresse (hébergeur…),
# les clients qui n'arrivent plus à le joindre la récupèrent ici tout seuls.
# Fichiers publiés sur la branche main du dépôt public (adresse du bot, version de l'addon publiée).
REPO_RAW = "https://raw.githubusercontent.com/GuillaumeClerc/BrowzForever/main/"
ADDRESS_URL = REPO_RAW + "client/adresse_bot.json"
ADDON_TOC_URL = REPO_RAW + "addon/BrowzForever/BrowzForever.toc"
# Sur le PC de Bellock seulement : clé privée et dépôt git, pour publier une nouvelle adresse depuis les réglages.
SIGN_KEY_PATH = os.path.join(os.path.expanduser("~"), "Documents", "BrowzClient", "signature_privee.json")
REPO_CLIENT_DIR = os.path.join(os.path.expanduser("~"), "Documents", "BrowzForever", "client")
FROZEN = getattr(sys, "frozen", False)          # True dans BrowzClient.exe (PyInstaller)
HERE = os.path.dirname(sys.executable if FROZEN else os.path.abspath(__file__))
CONFIG_PATH = os.path.join(HERE, "config.json")
STATE_PATH = os.path.join(HERE, "etat.json")
POLL_SECONDS = 3
RES_DIR = getattr(sys, "_MEIPASS", HERE)       # fichiers embarqués dans l'exe (icône)
# état du client, donné à la fenêtre des réglages (elle le demande sur le port local)
STATUS = {"v": CLIENT_VERSION, "pid": os.getpid(), "started": int(time.time()), "ok_t": 0, "err": "", "err_t": 0,
          "pending": 0, "bad_key": False, "bot_url": "", "wow": "", "wow_ok": False, "paused": False, "game": False,
          "addon_last": ""}


LOG_PATH = os.path.join(HERE, "browz_client.log")


def log(msg):
    line = "%s %s" % (time.strftime("%d/%m %H:%M:%S"), msg)
    if sys.stdout:
        try:
            print(line, flush=True)
        except (OSError, ValueError):
            pass
    try:   # journal sur disque (l'exe n'a pas de fenêtre) ; on repart à zéro au-delà de 1 Mo
        if os.path.exists(LOG_PATH) and os.path.getsize(LOG_PATH) > 1_000_000:
            os.replace(LOG_PATH, LOG_PATH + ".old")
        with open(LOG_PATH, "a", encoding="utf-8") as f:
            f.write(line + "\n")
    except OSError:
        pass


# ---------------------------------------------------------------- configuration / état
def load_json(path, default):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return default


def save_json(path, data):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
    os.replace(tmp, path)


def program_args(*extra):
    """Commande pour relancer ce programme (l'exe, ou le script Python pendant les essais)."""
    if FROZEN:
        return [sys.executable, *extra]
    return [sys.executable, os.path.abspath(__file__), *extra]


def fresh_env():
    """Environnement pour relancer l'exe : sans ça, PyInstaller (exe en un seul fichier) croit lancer un sous-processus
    de celui-ci et réutilise son dossier temporaire, effacé dès qu'il se ferme."""
    env = dict(os.environ)
    env["PYINSTALLER_RESET_ENVIRONMENT"] = "1"
    return env


def spawn(*extra):
    """Lance une copie de ce programme complètement détachée (ni console, ni entrées/sorties partagées) : un client
    lancé depuis un .bat ou une fenêtre lancée par le client ne doivent rien partager avec leur parent."""
    import subprocess
    flags = 0
    if os.name == "nt":
        flags = (getattr(subprocess, "DETACHED_PROCESS", 0x8) | getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0x200)
                 | (0 if FROZEN else getattr(subprocess, "CREATE_NO_WINDOW", 0)))
    subprocess.Popen(program_args(*extra), cwd=HERE, close_fds=True, creationflags=flags, env=fresh_env(),
                     stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


WINDOW = {}          # verrou de la fenêtre Companion, gardé tant qu'elle est ouverte


def window_lock():
    """Une seule fenêtre Companion à la fois : verrou Windows nommé, pris pour toute la vie de la fenêtre.
    None si une autre fenêtre l'a déjà (deux lancements en même temps : un seul gagne)."""
    if os.name != "nt":
        return True
    import ctypes
    from ctypes import wintypes
    k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    k32.CreateMutexW.restype = wintypes.HANDLE
    k32.CreateMutexW.argtypes = (wintypes.LPVOID, wintypes.BOOL, wintypes.LPCWSTR)
    h = k32.CreateMutexW(None, False, "Local\\" + APP_NAME.replace(" ", "") + "Fenetre")
    if not h:
        return True               # verrou impossible : on ouvre quand même
    if ctypes.get_last_error() == 183:          # ERROR_ALREADY_EXISTS
        k32.CloseHandle(h)
        return None
    WINDOW["lock"] = h
    return h


def focus_window():
    """Remet devant la fenêtre Companion déjà ouverte. True si elle existe."""
    if os.name != "nt":
        return False
    try:
        import ctypes
        from ctypes import wintypes
        user32 = ctypes.WinDLL("user32")
        user32.FindWindowW.restype = wintypes.HWND
        user32.FindWindowW.argtypes = (wintypes.LPCWSTR, wintypes.LPCWSTR)
        hwnd = user32.FindWindowW("TkTopLevel", APP_NAME)
        if not hwnd:
            return False
        if user32.IsIconic(hwnd):
            user32.ShowWindow(hwnd, 9)            # SW_RESTORE : réduite -> taille normale
        user32.SetForegroundWindow(hwnd)
        return True
    except (OSError, AttributeError):
        return False


def open_settings():
    """Ouvre la fenêtre Browz Forever Companion à côté du client (le client continue de tourner) ; si elle est déjà
    ouverte, elle passe devant au lieu d'en ouvrir une autre."""
    if focus_window():
        return
    try:
        spawn("--config")
    except OSError as e:
        log("Impossible d'ouvrir les réglages (%s)." % e)


def companion_shortcut(exe_path=None, startup=False):
    """Raccourci « Browz Forever Companion » sur le bureau (remplace l'ancien « Browz Forever - reglages ») et, à
    l'installation, raccourci de démarrage de Windows pour que le client se lance tout seul."""
    import shutil
    import subprocess
    exe_path = exe_path or sys.executable
    here = os.path.dirname(exe_path)
    q = lambda x: x.replace("'", "''")
    # icône posée à côté de l'exe : un raccourci qui pointe vers un .ico s'affiche tout de suite (avec l'exe,
    # Windows garde souvent l'ancienne icône en cache)
    ico = os.path.join(here, "browz.ico")
    try:
        shutil.copyfile(os.path.join(RES_DIR, "browz.ico"), ico)
    except OSError:
        ico = exe_path
    icon = ico if ico.endswith(".ico") else ico + ",0"
    ps = ("$d=[Environment]::GetFolderPath('Desktop'); "
          "Get-ChildItem -LiteralPath $d -Filter 'Browz Forever - r*glages.lnk' | Remove-Item -ErrorAction SilentlyContinue; "
          "$s=(New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $d 'Browz Forever Companion.lnk')); "
          "$s.TargetPath='%s'; $s.Arguments='--config'; $s.WorkingDirectory='%s'; $s.IconLocation='%s'; "
          "$s.Description='Browz Forever Companion : réglages et état du client'; $s.Save(); "
          % (q(exe_path), q(here), q(icon)))
    if startup:
        ps += ("$s=(New-Object -ComObject WScript.Shell).CreateShortcut([Environment]::GetFolderPath('Startup')"
               "+'\\Browz Forever.lnk'); $s.TargetPath='%s'; $s.WorkingDirectory='%s'; "
               "$s.Description='Browz Forever Companion - client pont'; $s.Save(); " % (q(exe_path), q(here)))
    ps += "Start-Process ie4uinit.exe -ArgumentList '-show' -WindowStyle Hidden -ErrorAction SilentlyContinue"
    try:
        subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", ps],
                       creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0), timeout=60)
    except (OSError, subprocess.SubprocessError) as e:
        log("Raccourcis impossibles (%s)." % e)


def self_install(inst):
    """Premier lancement de l'exe téléchargé (pas encore installé) : il se copie dans %LOCALAPPDATA%\\BrowzForever\\Client,
    crée les raccourcis (bureau + démarrage de Windows) et ouvre la fenêtre Companion. Plus besoin d'Installer.bat."""
    import shutil
    import subprocess
    dest = os.path.dirname(inst)
    os.makedirs(dest, exist_ok=True)
    shutil.copyfile(sys.executable, inst)
    for name in ("config.json", "etat.json"):      # réglages déjà faits à côté de l'exe téléchargé : on les garde
        src = os.path.join(HERE, name)
        if os.path.exists(src) and not os.path.exists(os.path.join(dest, name)):
            shutil.copyfile(src, os.path.join(dest, name))
    companion_shortcut(inst, startup=True)
    subprocess.Popen([inst, "--config"], cwd=dest, close_fds=True, env=fresh_env())


def load_config():
    cfg = load_json(CONFIG_PATH, None)
    if cfg is None:
        cfg = {"wow_path": "", "bot_url": "", "cle_guilde": ""}
        save_json(CONFIG_PATH, cfg)
        log("config.json créé : renseigne bot_url et cle_guilde (mode test possible sans).")
    if not cfg.get("bot_url"):          # nouvelle installation : l'adresse publiée par Bellock
        pub = published_address()
        if pub:
            cfg["bot_url"], cfg["adresse_t"] = pub["url"], pub["t"]
            save_json(CONFIG_PATH, cfg)
    return cfg


def configured(cfg):
    return bool((cfg.get("bot_url") and cfg.get("cle_guilde")) or cfg.get("webhook_url"))


# ---------------------------------------------------------------- adresse du bot publiée (signée)
def _get(url, timeout=15):
    req = urllib.request.Request(url, headers={"User-Agent": "BrowzClient", "Cache-Control": "no-cache"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


def published_address():
    """L'adresse du bot publiée par Bellock sur GitHub, si sa signature est bonne : {"url", "t"} ou None."""
    try:
        bust = "?n=%d" % int(time.time())
        data = _get(ADDRESS_URL + bust)
        sig = _get(ADDRESS_URL + ".sig" + bust).decode("ascii", "replace")
    except (urllib.error.URLError, OSError):
        return None
    if not signature_ok(data, sig):
        log("Adresse du bot publiée : signature invalide, ignorée.")
        return None
    try:
        d = json.loads(data.decode("utf-8"))
    except ValueError:
        return None
    url = str(d.get("url") or "")
    if not re.match(r"^https?://[^\s/]+", url):
        return None
    return {"url": url.rstrip("/"), "t": int(d.get("t") or 0)}


def adopt_published_address(cfg):
    """Bot injoignable : on regarde si Bellock a publié une nouvelle adresse. True si on vient d'en changer."""
    pub = published_address()
    if not pub or pub["url"] == (cfg.get("bot_url") or "").rstrip("/") or pub["t"] <= int(cfg.get("adresse_t") or 0):
        return False
    log("Nouvelle adresse du bot publiée par Bellock : %s (avant : %s)." % (pub["url"], cfg.get("bot_url")))
    cfg["bot_url"], cfg["adresse_t"] = pub["url"], pub["t"]
    disk = load_json(CONFIG_PATH, {}) or {}
    disk.update(bot_url=pub["url"], adresse_t=pub["t"])
    save_json(CONFIG_PATH, disk)
    return True


def sign_bytes(data, n, d):
    import hashlib
    k = (n.bit_length() + 7) // 8
    t = bytes.fromhex("3031300d060960864801650304020105000420") + hashlib.sha256(data).digest()
    em = b"\x00\x01" + b"\xff" * (k - len(t) - 3) + b"\x00" + t
    return pow(int.from_bytes(em, "big"), d, n).to_bytes(k, "big")


def can_publish():
    return os.path.exists(SIGN_KEY_PATH) and os.path.isdir(REPO_CLIENT_DIR)


def publish_address(url):
    """PC de Bellock : signe l'adresse et l'écrit dans le dépôt git (à pousser ensuite avec GitHub Desktop)."""
    key = load_json(SIGN_KEY_PATH, None)
    n, d = int(key["n"], 16), int(key["d"], 16)
    data = json.dumps({"url": url.rstrip("/"), "t": int(time.time())}, ensure_ascii=False).encode("utf-8")
    sig = sign_bytes(data, n, d)
    if not signature_ok(data, sig.hex()):
        raise OSError("la clé privée ne correspond pas à la clé publique du client")
    dest = os.path.join(REPO_CLIENT_DIR, "adresse_bot.json")
    with open(dest, "wb") as f:
        f.write(data)
    with open(dest + ".sig", "w", encoding="ascii") as f:
        f.write(sig.hex())
    return dest


# ---------------------------------------------------------------- fenêtre Browz Forever Companion
STATUS_WHY = {"why": ""}     # fenêtre : pourquoi la dernière demande d'état n'a rien donné (diagnostic)


def client_status():
    """État du client qui tourne : dict, {} si c'est une ancienne version muette, None s'il ne tourne pas."""
    import socket
    buf = b""
    # Sous Windows, se connecter à un port où personne n'écoute n'échoue qu'au bout d'environ 2 s (« refusé » après
    # plusieurs essais) : un échec ou un délai dépassé PENDANT la connexion veut donc dire « client arrêté ».
    try:
        c = socket.create_connection(("127.0.0.1", LOCK_PORT), timeout=5)
    except OSError:
        return None
    try:
        with c:
            c.settimeout(2)
            c.sendall(b"STAT")
            while True:
                chunk = c.recv(65536)
                if not chunk:
                    break
                buf += chunk
    except socket.timeout:
        STATUS_WHY["why"] = "pas de réponse en 2 s (%d octets reçus)" % len(buf)
        return {}
    except ConnectionRefusedError:
        return None
    except OSError as e:
        STATUS_WHY["why"] = "erreur %s" % e
        return None if not buf else {}
    if not buf:
        STATUS_WHY["why"] = "réponse vide"
        return {}
    try:
        return json.loads(buf.decode("utf-8"))
    except ValueError as e:
        STATUS_WHY["why"] = "réponse illisible (%s) : %r" % (e, buf[:60])
        return {}


def latest_release():
    """(version, url de l'exe, url de la signature) de la plus récente version publiée, ou None."""
    try:
        req = urllib.request.Request(UPDATE_URL, headers={"User-Agent": "BrowzClient", "Accept": "application/vnd.github+json"})
        with urllib.request.urlopen(req, timeout=20) as r:
            releases = json.loads(r.read().decode("utf-8"))
    except (urllib.error.URLError, OSError, ValueError):
        return None
    best = (0, None, None)
    for rel in releases if isinstance(releases, list) else []:
        m = re.match(r"^client-v(\d+)$", str(rel.get("tag_name", "")))
        if not m or rel.get("draft") or rel.get("prerelease") or int(m.group(1)) <= best[0]:
            continue
        asset = next((a for a in rel.get("assets", []) if a.get("name") == "BrowzClient.exe"), None)
        sig = next((a for a in rel.get("assets", []) if a.get("name") == "BrowzClient.exe.sig"), None)
        if asset and sig:
            best = (int(m.group(1)), asset.get("browser_download_url"), sig.get("browser_download_url"))
    return best if best[1] else None


def ago(t):
    s = max(0, int(time.time() - t))
    if s < 60:
        return "il y a %d s" % s
    if s < 3600:
        return "il y a %d min" % (s // 60)
    if s < 86400:
        return "il y a %d h" % (s // 3600)
    return "il y a %d j" % (s // 86400)


def settings_window():
    """Browz Forever Companion : réglages, état du client, redémarrage, mises à jour. Le client tourne à côté."""
    import threading
    import tkinter as tk
    from tkinter import filedialog, messagebox

    GREEN, RED, ORANGE, GREY = "#1e8e3e", "#c5221f", "#d97706", "#666666"
    if window_lock() is None:      # déjà ouverte (double-clic, clics répétés) : on la remet devant
        focus_window()
        return
    cfg = load_json(CONFIG_PATH, None) or {"wow_path": "", "bot_url": "", "cle_guilde": ""}
    if not cfg.get("bot_url"):
        pub = published_address()
        if pub:
            cfg["bot_url"], cfg["adresse_t"] = pub["url"], pub["t"]

    root = tk.Tk()
    root.title(APP_NAME)
    root.resizable(False, False)
    try:
        icon = tk.PhotoImage(file=os.path.join(RES_DIR, "browz.png"))
        root.iconphoto(True, icon)
    except (tk.TclError, OSError):
        pass
    try:
        root.iconbitmap(default=os.path.join(RES_DIR, "browz.ico"))
    except (tk.TclError, OSError):
        pass

    head = tk.Frame(root)
    head.grid(row=0, columnspan=3, sticky="we", padx=10, pady=(10, 2))
    try:
        tk.Label(head, image=icon).pack(side="left", padx=(0, 8))
    except (NameError, tk.TclError):
        pass
    tk.Label(head, text=APP_NAME, font=("Segoe UI", 14, "bold")).pack(anchor="w")
    tk.Label(head, text="Relie ton jeu au Discord de la guilde. Ta clé : commande /browz cle sur Discord.",
             fg=GREY).pack(anchor="w")

    fields = {}
    for i, (key, label) in enumerate((("bot_url", "Adresse du bot"), ("cle_guilde", "Clé de pont"),
                                       ("wow_path", "Dossier de WoW Forever")), start=1):
        tk.Label(root, text=label).grid(row=i, column=0, sticky="w", padx=10, pady=3)
        v = tk.StringVar(value=cfg.get(key) or "")
        tk.Entry(root, textvariable=v, width=52, show="•" if key == "cle_guilde" else "").grid(row=i, column=1, padx=4)
        fields[key] = v
    def pick_wow():
        p = filedialog.askdirectory(initialdir=fields["wow_path"].get() or None)
        if p:
            fields["wow_path"].set(wow_fix(os.path.normpath(p)))
    tk.Button(root, text="…", command=pick_wow).grid(row=3, column=2, padx=(0, 10))

    msg = tk.StringVar()
    view = {"status": None, "update": None, "restarting": False}

    def save(quiet=False):
        disk = load_json(CONFIG_PATH, {}) or {}
        changed_url = fields["bot_url"].get().strip().rstrip("/") != (disk.get("bot_url") or "").rstrip("/")
        for k, v in fields.items():
            disk[k] = v.get().strip()
        if changed_url:
            disk.pop("adresse_t", None)
        save_json(CONFIG_PATH, disk)
        send_client(b"WAKE")              # le client en veille relit ses réglages tout de suite
        if not quiet:
            msg.set("Enregistré : le client l'applique tout de suite.")
        if not view["status"]:            # client arrêté, ou ancienne version qui ne relit pas ses réglages
            restart()

    def restart():
        view["restarting"] = True
        msg.set("Redémarrage du client…")
        try:
            spawn("--client")
        except OSError as e:
            msg.set("Impossible de lancer le client : %s" % e)

    def check_update():
        msg.set("Recherche d'une nouvelle version…")

        def work():
            view["update"] = latest_release() or "erreur"
        threading.Thread(target=work, daemon=True).start()

    def open_log():
        try:
            os.startfile(LOG_PATH)
        except (OSError, AttributeError):
            msg.set("Journal : %s" % LOG_PATH)

    def publish():
        url = fields["bot_url"].get().strip()
        if not url:
            return
        if not messagebox.askyesno(APP_NAME, "Publier %s pour toute la guilde ?\n\nLes clients qui n'arrivent plus "
                                   "à joindre le bot prendront cette adresse tout seuls." % url):
            return
        try:
            dest = publish_address(url)
        except (OSError, ValueError, KeyError, TypeError) as e:
            messagebox.showerror(APP_NAME, "Publication impossible : %s" % e)
            return
        save(quiet=True)
        messagebox.showinfo(APP_NAME, "Adresse signée et écrite dans ton dépôt :\n%s\n\nDernière étape : GitHub Desktop → "
                                      "commit « Adresse du bot » → Push origin." % dest)

    bar = tk.Frame(root)
    bar.grid(row=4, columnspan=3, pady=(8, 4))
    tk.Button(bar, text="Enregistrer", width=14, command=save).pack(side="left", padx=3)
    tk.Button(bar, text="Redémarrer le client", width=18, command=restart).pack(side="left", padx=3)
    tk.Button(bar, text="Chercher une mise à jour", width=21, command=check_update).pack(side="left", padx=3)
    tk.Button(bar, text="Journal", width=9, command=open_log).pack(side="left", padx=3)

    def toggle_pause():
        st = view["status"] or {}
        if send_client(b"RESUME" if st.get("paused") else b"PAUSE"):
            msg.set("Reprise du client…" if st.get("paused") else "Client en pause jusqu'à « Reprendre » ou au "
                    "prochain démarrage du PC.")
        else:
            msg.set("Le client ne tourne pas.")
    pause_btn = tk.Button(bar, text="Pause", width=10, command=toggle_pause)
    pause_btn.pack(side="left", padx=3)
    if can_publish():
        tk.Button(root, text="Publier cette adresse pour toute la guilde (Bellock)", command=publish).grid(
            row=5, columnspan=3, pady=(0, 4))

    box = tk.LabelFrame(root, text=" État ", padx=8, pady=4)
    box.grid(row=6, columnspan=3, sticky="we", padx=10, pady=(4, 4))
    rows = {}
    for i, key in enumerate(("jeu", "client", "bot", "attente", "version")):
        tk.Label(box, text={"jeu": "Jeu", "client": "Client", "bot": "Bot", "attente": "En attente",
                            "version": "Version"}[key],
                 width=10, anchor="w").grid(row=i, column=0, sticky="w")
        lab = tk.Label(box, anchor="w", justify="left", wraplength=470)
        lab.grid(row=i, column=1, sticky="w")
        rows[key] = lab
    tk.Label(root, textvariable=msg, fg=GREY).grid(row=7, columnspan=3, pady=(0, 8))

    def show(key, text, color):
        rows[key].config(text=text, fg=color)

    def ask_status():          # dans un fil : la fenêtre ne gèle pas si le client met du temps à répondre
        st = client_status()
        view["mute"] = view.get("mute", 0) + 1 if st == {} else 0
        view["fresh"] = st
        view["asking"] = False

    def refresh():
        if not view.get("asking"):
            view["asking"] = True
            threading.Thread(target=ask_status, daemon=True).start()
        if "fresh" not in view:        # première réponse pas encore arrivée
            root.after(100, refresh)
            return
        st = view["fresh"]
        view["status"] = st
        if st == {} and view.get("mute", 0) < 3:
            show("client", "● En marche (démarrage…)", ORANGE)
            show("bot", "—", GREY)
            show("attente", "—", GREY)
        elif st is None:
            show("client", "● Arrêté" + (" (démarrage…)" if view["restarting"] else ""), ORANGE if view["restarting"] else RED)
            show("bot", "—", GREY)
            show("attente", "—", GREY)
        elif not st:
            show("client", "● En marche, état illisible : %s. Clique « Redémarrer le client »." % STATUS_WHY["why"], ORANGE)
            if not view.get("why_logged"):
                view["why_logged"] = True
                log("Fenêtre Companion : état du client illisible (%s)." % STATUS_WHY["why"])
            show("bot", "état inconnu", GREY)
            show("attente", "—", GREY)
        else:
            if view["restarting"] and st.get("pid") and st.get("started", 0) > time.time() - 120:
                view["restarting"] = False
                msg.set("Client redémarré.")
            since = ago(st.get("started", time.time())).replace("il y a ", "")
            if st.get("paused"):
                show("client", "● En pause : rien n'est envoyé. « Reprendre » (ou redémarrer le PC) pour relancer.",
                     ORANGE)
            elif "game" in st and not st["game"]:
                show("client", "● En veille (jeu fermé) : il se réveille quand WoW Forever se lance.", GREEN)
            else:
                show("client", "● En marche depuis %s" % since, GREEN)
            if st.get("bad_key"):
                show("bot", "✖ Clé de pont refusée : tape /browz cle sur Discord et colle la nouvelle clé.", RED)
            elif st.get("err_t", 0) > st.get("ok_t", 0):
                since = st.get("ok_t") or st.get("started")
                show("bot", "✖ Injoignable (%s) : dernier contact réussi %s" % (st.get("err"), ago(since) if st.get("ok_t") else "jamais"), RED)
            elif st.get("ok_t"):
                show("bot", "✔ Connecté (dernier échange %s)" % ago(st["ok_t"]), GREEN)
            else:
                show("bot", "… en attente du premier échange", GREY)
            n = st.get("pending", 0)
            show("attente", "%d envoi(s)" % n if n else "rien, tout est envoyé", ORANGE if n else GREEN)
        up = view["update"]
        run_v = (st or {}).get("v") or CLIENT_VERSION
        if up == "erreur":
            view["update"] = None
            msg.set("GitHub injoignable : réessaie plus tard.")
        elif up:
            view["update"] = None
            if up[0] > run_v:
                if messagebox.askyesno(APP_NAME, "La version %d est disponible (tu as la %d). L'installer maintenant ?\n\n"
                                       "Le client redémarre et se met à jour tout seul." % (up[0], run_v)):
                    restart()
                    msg.set("Mise à jour en cours : rouvre cette fenêtre une fois le client redémarré.")
            else:
                msg.set("Tu as la dernière version (%d)." % run_v)
        show("version", "v%d" % run_v, GREY)
        pause_btn.config(text="Reprendre" if (st or {}).get("paused") else "Pause",
                         state="normal" if st else "disabled")
        if view.get("searching"):
            show("jeu", "… recherche du dossier de WoW Forever", GREY)
        elif wow_ok(fields["wow_path"].get().strip()):
            have, last = addon_version(fields["wow_path"].get().strip()), (st or {}).get("addon_last") or ""
            if have and last and version_key(have) < version_key(last):
                show("jeu", "Addon %s : la version %s est disponible, mets-le à jour avec CurseForge." % (have, last),
                     ORANGE)
            elif have and last:
                show("jeu", "✔ Addon %s, à jour" % have, GREEN)
            else:
                show("jeu", "✔ Addon %s trouvé dans ce dossier" % have, GREEN)
        else:
            show("jeu", "✖ " + WOW_BAD, RED)
        if view.get("found") is not None:
            found, view["found"] = view["found"], None
            if found:
                fields["wow_path"].set(found)
                save(quiet=True)
                msg.set("Dossier de WoW Forever trouvé tout seul et enregistré.")
        root.after(1000, refresh)

    def search_wow():
        view["found"] = find_wow(deep=True)
        view["searching"] = False
    if not wow_ok(fields["wow_path"].get().strip()):
        fixed = wow_fix(fields["wow_path"].get().strip())
        if wow_ok(fixed):
            view["found"] = fixed
        else:
            view["searching"] = True
            threading.Thread(target=search_wow, daemon=True).start()
    first = client_status()
    view["fresh"] = view["status"] = first
    if first is None and configured(cfg) and FROZEN:   # le client devrait tourner : on le démarre
        restart()
    refresh()
    root.mainloop()


# ---------------------------------------------------------------- mise à jour automatique (exe seulement)
# Le client regarde les « Releases » du dépôt GitHub : s'il y trouve une version plus récente (étiquette
# « client-vNN » avec un fichier BrowzClient.exe), il la télécharge, prend sa place et redémarre tout seul.
def signature_ok(data, sig_hex):
    """Vérifie la signature RSA (PKCS#1 v1.5, SHA-256) d'un exe téléchargé avec la clé publique ci-dessus."""
    import hashlib
    try:
        sig = bytes.fromhex(sig_hex.strip())
    except ValueError:
        return False
    k = (UPDATE_KEY_N.bit_length() + 7) // 8
    if len(sig) != k:
        return False
    em = pow(int.from_bytes(sig, "big"), UPDATE_KEY_E, UPDATE_KEY_N).to_bytes(k, "big")
    t = bytes.fromhex("3031300d060960864801650304020105000420") + hashlib.sha256(data).digest()
    return em == b"\x00\x01" + b"\xff" * (k - len(t) - 3) + b"\x00" + t


def check_update(lock):
    if not FROZEN:
        return
    rel = latest_release()
    if not rel or rel[0] <= CLIENT_VERSION:
        return
    best, url, sig_url = rel
    if not url.startswith("https://github.com/GuillaumeClerc/BrowzForever/"):
        return
    exe = sys.executable
    new, old = exe + ".new", exe + ".old"
    try:
        log("Nouvelle version du client (v%d) : téléchargement…" % best)
        req = urllib.request.Request(url, headers={"User-Agent": "BrowzClient"})
        with urllib.request.urlopen(req, timeout=120) as r:
            data = r.read()
        req = urllib.request.Request(sig_url, headers={"User-Agent": "BrowzClient"})
        with urllib.request.urlopen(req, timeout=30) as r:
            sig_hex = r.read().decode("ascii", "replace")
        if data[:2] != b"MZ" or len(data) < 1_000_000:
            raise OSError("fichier téléchargé invalide")
        if not signature_ok(data, sig_hex):
            raise OSError("signature invalide : cette version n'a pas été signée par Bellock, elle est ignorée")
        with open(new, "wb") as f:
            f.write(data)
        if os.path.exists(old):
            os.remove(old)
        os.replace(exe, old)          # Windows permet de renommer un exe en cours d'exécution
        os.replace(new, exe)
    except OSError as e:
        log("Mise à jour impossible (%s) : on garde la version %d." % (e, CLIENT_VERSION))
        try:
            if os.path.exists(new):
                os.remove(new)
        except OSError:
            pass
        return
    log("Client mis à jour en v%d : redémarrage." % best)
    import subprocess
    if lock:
        lock.close()
    subprocess.Popen([exe], cwd=HERE, close_fds=True, env=fresh_env())
    os._exit(0)


def restart_self(lock, why):
    log(why)
    if lock:
        lock.close()
    spawn("--client")
    os._exit(0)


LOCK_PORT = 47321


def single_instance():
    """Un seul client à la fois. Le client qui tourne écoute sur un port local : relancer l'exe lui demande de
    s'arrêter, et le nouveau prend sa place (il vérifie au passage s'il y a une mise à jour)."""
    import socket
    import threading
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    if os.name == "nt" and hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
        s.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
    else:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        s.bind(("127.0.0.1", LOCK_PORT))
        s.listen(1)
    except OSError:
        s.close()
        return None

    def listen():
        while True:
            try:
                conn, _ = s.accept()
                conn.settimeout(3)
                msg = conn.recv(16)
                if msg.startswith(b"STAT"):    # la fenêtre des réglages demande l'état du client
                    try:
                        conn.sendall(json.dumps(STATUS, ensure_ascii=False, default=str).encode("utf-8"))
                    except Exception as e:     # jamais de plantage du fil d'écoute (sinon plus de STOP non plus)
                        log("État demandé par la fenêtre : réponse impossible (%r)." % e)
                    conn.close()
                    continue
                try:
                    while conn.recv(16):   # on laisse l'autre côté fermer en premier (port libéré tout de suite)
                        pass
                except OSError:
                    pass
                conn.close()
            except OSError as e:
                log("Port local du client fermé (%s) : la fenêtre ne pourra plus voir son état." % e)
                return
            if msg.startswith(b"PAUSE"):
                set_paused(True)
            elif msg.startswith(b"RESUME"):
                set_paused(False)
            elif msg.startswith(b"WAKE"):
                WAKE.set()
            if msg.startswith(b"STOP"):
                log("Un nouveau lancement du client prend la relève : arrêt de celui-ci.")
                os._exit(0)
    threading.Thread(target=listen, daemon=True).start()
    return s          # garder la référence : le port reste pris tant que le client tourne


def ask_running_client_to_stop():
    import socket
    try:
        with socket.create_connection(("127.0.0.1", LOCK_PORT), timeout=3) as c:
            c.sendall(b"STOP")
        return True
    except OSError:
        return False


# ---------------------------------------------------------------- veille, pause, icône de notification
# Le client ne travaille que quand le jeu tourne. Jeu fermé (ou pause), il dort sans rien vérifier : il est
# réveillé par un événement — la fenêtre du jeu passe au premier plan (crochet Windows), la fenêtre Companion
# (réglages enregistrés, pause, reprise) ou l'icône de notification.
WAKE = threading.Event()
TRAY = {}            # icône de notification (si pystray est là) : {"refresh": fonction}


def tray_refresh():
    fn = TRAY.get("refresh")
    if fn:
        try:
            fn()
        except Exception:
            pass


def set_paused(on):
    """Pause manuelle : gardée en mémoire seulement, jamais sur le disque (un redémarrage du PC la lève)."""
    if STATUS["paused"] == bool(on):
        return
    STATUS["paused"] = bool(on)
    log("Companion en pause jusqu'à « Reprendre » ou au prochain démarrage." if on else "Companion : reprise.")
    tray_refresh()
    WAKE.set()


def quit_client():
    log("Companion quitté (icône de notification). Il repart au prochain démarrage du PC ou en ouvrant Browz Forever Companion.")
    os._exit(0)


def _norm(p):
    return os.path.normcase(os.path.normpath(p)) if p else ""


def _k32():
    import ctypes
    from ctypes import wintypes
    k32 = ctypes.WinDLL("kernel32")
    k32.OpenProcess.restype = wintypes.HANDLE
    k32.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
    k32.QueryFullProcessImageNameW.argtypes = (wintypes.HANDLE, wintypes.DWORD, wintypes.LPWSTR,
                                               ctypes.POINTER(wintypes.DWORD))
    k32.WaitForSingleObject.argtypes = (wintypes.HANDLE, wintypes.DWORD)
    k32.WaitForSingleObject.restype = wintypes.DWORD
    k32.CloseHandle.argtypes = (wintypes.HANDLE,)
    return k32


def pid_dir(pid):
    """Dossier du programme d'un processus ("" si illisible)."""
    import ctypes
    from ctypes import wintypes
    k32 = _k32()
    h = k32.OpenProcess(0x1000, False, pid)          # PROCESS_QUERY_LIMITED_INFORMATION
    if not h:
        return ""
    try:
        buf, size = ctypes.create_unicode_buffer(32768), wintypes.DWORD(32768)
        return os.path.dirname(buf.value) if k32.QueryFullProcessImageNameW(h, 0, buf, ctypes.byref(size)) else ""
    finally:
        k32.CloseHandle(h)


def all_pids():
    import ctypes
    from ctypes import wintypes
    pids, got = (wintypes.DWORD * 8192)(), wintypes.DWORD()
    if not ctypes.WinDLL("psapi").EnumProcesses(pids, ctypes.sizeof(pids), ctypes.byref(got)):
        return []
    return list(pids[:got.value // ctypes.sizeof(wintypes.DWORD)])


class GameWatch:
    """Le jeu (un programme lancé depuis le dossier de WoW Forever) tourne-t-il ? Sans Windows : toujours « oui »."""

    def __init__(self, wow):
        self.wow = _norm(wow)
        self.handle = None
        self.seen = None          # (pid, dossier) vu au premier plan par le crochet
        self.available = os.name == "nt"

    def _open(self, pid):
        h = _k32().OpenProcess(0x00100000 | 0x1000, False, pid)   # SYNCHRONIZE | QUERY_LIMITED_INFORMATION
        if h:
            self.handle = h
        return bool(h)

    def find(self):
        """Au démarrage du client : le jeu tourne peut-être déjà."""
        if not self.available:
            return
        try:
            for pid in all_pids():
                if self.wow and _norm(pid_dir(pid)) == self.wow and self._open(pid):
                    return
        except (OSError, AttributeError, ValueError):
            pass

    def running(self):
        if not self.available:
            return True
        if self.handle is None and self.seen and _norm(self.seen[1]) == self.wow:
            self._open(self.seen[0])
        self.seen = None
        if self.handle is None:
            return False
        if _k32().WaitForSingleObject(self.handle, 0) == 0x102:   # WAIT_TIMEOUT : toujours en vie
            return True
        _k32().CloseHandle(self.handle)
        self.handle = None
        return False

    def hook(self):
        """Crochet Windows sur le changement de fenêtre au premier plan : le lancement du jeu réveille le client.
        Si le dossier réglé est faux, une fenêtre lancée depuis un dossier qui contient l'addon le donne."""
        if not self.available:
            return

        def run():
            try:
                import ctypes
                from ctypes import wintypes
                user32 = ctypes.WinDLL("user32")
                proc_t = ctypes.WINFUNCTYPE(None, wintypes.HANDLE, wintypes.DWORD, wintypes.HWND, wintypes.LONG,
                                            wintypes.LONG, wintypes.DWORD, wintypes.DWORD)

                def on_foreground(_hook, _event, hwnd, _obj, _child, _thread, _t):
                    try:
                        pid = wintypes.DWORD()
                        user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
                        if self.handle is not None or not pid.value:
                            return
                        d = pid_dir(pid.value)
                        if d and (_norm(d) == self.wow or (not wow_ok(self.wow) and wow_ok(d))):
                            self.seen = (pid.value, d)
                            WAKE.set()
                    except Exception:
                        pass

                self._proc = proc_t(on_foreground)          # garder la référence (sinon le crochet plante)
                user32.SetWinEventHook.restype = wintypes.HANDLE
                user32.SetWinEventHook.argtypes = (wintypes.DWORD, wintypes.DWORD, wintypes.HMODULE, proc_t,
                                                   wintypes.DWORD, wintypes.DWORD, wintypes.DWORD)
                if not user32.SetWinEventHook(3, 3, None, self._proc, 0, 0, 0):   # EVENT_SYSTEM_FOREGROUND
                    raise OSError("SetWinEventHook")
                msg = wintypes.MSG()
                while user32.GetMessageW(ctypes.byref(msg), None, 0, 0) > 0:
                    user32.TranslateMessage(ctypes.byref(msg))
                    user32.DispatchMessageW(ctypes.byref(msg))
            except Exception as e:
                log("Détection du lancement du jeu indisponible (%s) : le client reste éveillé." % e)
                self.available = False
                WAKE.set()
        threading.Thread(target=run, daemon=True).start()


def start_tray():
    """Icône dans la zone de notification (en bas à droite) : ouvrir, pause / reprise, quitter."""
    try:
        import pystray
        from PIL import Image, ImageOps
    except ImportError:
        return
    try:
        img = Image.open(os.path.join(RES_DIR, "browz.png")).convert("RGBA")
        grey = ImageOps.grayscale(img).convert("RGBA")
        grey.putalpha(img.getchannel("A"))
    except (OSError, ValueError):
        return

    def tip():
        if STATUS["paused"]:
            return "%s : en pause" % APP_NAME
        return "%s : %s" % (APP_NAME, "en marche" if STATUS["game"] else "en veille (jeu fermé)")

    icon = pystray.Icon("BrowzForeverCompanion", img, tip(), pystray.Menu(
        pystray.MenuItem("Ouvrir Browz Forever Companion", lambda: open_settings(), default=True),
        pystray.MenuItem(lambda _: "Reprendre" if STATUS["paused"] else "Mettre en pause",
                         lambda: set_paused(not STATUS["paused"])),
        pystray.MenuItem("Quitter", lambda: (icon.stop(), quit_client()))))

    def refresh():
        icon.icon = grey if STATUS["paused"] else img
        icon.title = tip()
        icon.update_menu()
    TRAY["refresh"] = refresh
    threading.Thread(target=icon.run, daemon=True).start()


def send_client(cmd):
    """Commande au client qui tourne (fenêtre Companion) : PAUSE, RESUME, WAKE."""
    import socket
    try:
        with socket.create_connection(("127.0.0.1", LOCK_PORT), timeout=3) as c:
            c.sendall(cmd)
        return True
    except OSError:
        return False


# ---------------------------------------------------------------- version de l'addon
def toc_version(text):
    m = re.search(r"^##\s*Version:\s*(\S+)", text or "", re.M)
    return m.group(1) if m else ""


def addon_version(wow):
    """Version de l'addon installé (ligne « ## Version » de son .toc)."""
    if not wow_ok(wow):
        return ""
    d = os.path.join(wow, ADDON_DIR)
    try:
        with open(os.path.join(d, os.path.basename(d) + ".toc"), encoding="utf-8", errors="replace") as f:
            return toc_version(f.read())
    except OSError:
        return ""


def latest_addon_version():
    """Dernière version publiée : celle du .toc sur la branche main du dépôt (c'est ce qui publie sur CurseForge)."""
    try:
        return toc_version(_get(ADDON_TOC_URL).decode("utf-8", "replace"))
    except (OSError, ValueError):
        return ""


def version_key(v):
    return tuple(int(x) for x in re.findall(r"\d+", v or ""))


# ---------------------------------------------------------------- lecture des SavedVariables
class LuaParser:
    """Lit le format des SavedVariables de WoW (tables, chaînes, nombres, booléens, nil)."""
    TOKEN = re.compile(r'\s*(?:(--[^\n]*)|("(?:[^"\\]|\\.)*")|(\[|\]|\{|\}|=|,|;)|'
                       r'(-?(?:0x[0-9a-fA-F]+|\d+\.?\d*(?:[eE][-+]?\d+)?|\.\d+))|([A-Za-z_][A-Za-z0-9_]*))', re.S)

    def __init__(self, text):
        self.tokens = []
        pos = 0
        while pos < len(text):
            m = self.TOKEN.match(text, pos)
            if not m or m.end() == pos:
                if text[pos:].strip() == "":
                    break
                raise ValueError("Lua illisible vers la position %d" % pos)
            pos = m.end()
            comment, string, sym, num, name = m.groups()
            if comment:
                continue
            if string is not None:
                self.tokens.append(("str", self._unescape(string[1:-1])))
            elif sym:
                self.tokens.append(("sym", sym))
            elif num:
                self.tokens.append(("num", float(int(num, 16)) if num.lower().startswith(("0x", "-0x")) else float(num)))
            elif name:
                self.tokens.append(("name", name))
        self.i = 0

    @staticmethod
    def _unescape(s):
        out, i = [], 0
        while i < len(s):
            c = s[i]
            if c == "\\" and i + 1 < len(s):
                n = s[i + 1]
                if n.isdigit():
                    j = i + 1
                    while j < len(s) and j < i + 4 and s[j].isdigit():
                        j += 1
                    out.append(chr(int(s[i + 1:j])))
                    i = j
                    continue
                out.append({"n": "\n", "t": "\t", "r": "\r"}.get(n, n))
                i += 2
                continue
            out.append(c)
            i += 1
        # les octets UTF-8 échappés en \ddd sont recollés ici
        try:
            return "".join(out).encode("latin-1").decode("utf-8")
        except (UnicodeEncodeError, UnicodeDecodeError):
            return "".join(out)

    def peek(self):
        return self.tokens[self.i] if self.i < len(self.tokens) else (None, None)

    def take(self):
        t = self.peek()
        self.i += 1
        return t

    def value(self):
        kind, v = self.take()
        if kind in ("str",):
            return v
        if kind == "num":
            return int(v) if v.is_integer() else v
        if kind == "name":
            return {"true": True, "false": False, "nil": None}.get(v, v)
        if kind == "sym" and v == "{":
            return self.table()
        raise ValueError("valeur inattendue : %r" % (v,))

    def table(self):
        arr, obj, n = [], {}, 0
        while True:
            kind, v = self.peek()
            if kind == "sym" and v == "}":
                self.take()
                break
            if kind == "sym" and v == "[":
                self.take()
                key = self.value()
                self.take()  # ]
                self.take()  # =
                obj[key] = self.value()
            else:
                n += 1
                obj[n] = self.value()
            kind, v = self.peek()
            if kind == "sym" and v in (",", ";"):
                self.take()
        # tableau Lua (clés 1..n) -> liste Python
        if obj and all(isinstance(k, int) for k in obj) and sorted(obj) == list(range(1, len(obj) + 1)):
            return [obj[k] for k in range(1, len(obj) + 1)]
        return obj

    def assignments(self):
        out = {}
        while self.i < len(self.tokens):
            kind, name = self.take()
            if kind != "name":
                continue
            self.take()  # =
            out[name] = self.value()
        return out


def find_savedvars(wow):
    base = os.path.join(wow, "WTF", "Account")
    best = None
    for acc in os.listdir(base) if os.path.isdir(base) else []:
        p = os.path.join(base, acc, "SavedVariables", "BrowzForever.lua")
        if os.path.isfile(p) and (best is None or os.path.getmtime(p) > os.path.getmtime(best)):
            best = p
    return best


# ---------------------------------------------------------------- dossier du jeu (trouvé tout seul, rien en dur)
# Le bon dossier est celui qui contient l'addon BrowzForever. On le cherche comme CurseForge / WowUp :
#  1. la liste des jeux installés tenue par Battle.net (product.db, dans %ProgramData%) ;
#  2. le dossier du jeu s'il est lancé ;
#  3. en dernier recours, les disques (quelques niveaux de dossiers).
ADDON_DIR = os.path.join("Interface", "AddOns", "BrowzForever")


def wow_ok(path):
    return bool(path) and os.path.isdir(os.path.join(path, ADDON_DIR))


def wow_fix(path):
    """Le dossier choisi, ou le sous-dossier qui contient l'addon (si on a pris « World of Warcraft » au lieu du
    dossier de la version du jeu)."""
    if not path or wow_ok(path):
        return path
    try:
        subs = [e.path for e in os.scandir(path) if e.is_dir()]
    except OSError:
        return path
    good = [p for p in subs if wow_ok(p)]
    return good[0] if len(good) == 1 else path


def _pb_fields(buf):
    """Décode un message protobuf sans connaître son schéma : liste de (numéro, valeur)."""
    out, i, n = [], 0, len(buf)

    def varint():
        nonlocal i
        v = shift = 0
        while True:
            if i >= n or shift > 63:
                raise ValueError("varint")
            b = buf[i]
            i += 1
            v |= (b & 0x7F) << shift
            if not b & 0x80:
                return v
            shift += 7

    while i < n:
        key = varint()
        num, kind = key >> 3, key & 7
        if num == 0:
            raise ValueError("champ 0")
        if kind == 0:
            out.append((num, varint()))
        elif kind == 1:
            i += 8
        elif kind == 5:
            i += 4
        elif kind == 2:
            ln = varint()
            if i + ln > n:
                raise ValueError("longueur")
            out.append((num, buf[i:i + ln]))
            i += ln
        else:
            raise ValueError("type")
        if i > n:
            raise ValueError("fin")
    return out


def _pb_strings(buf, depth=0, out=None):
    """Toutes les chaînes d'un message protobuf, sous-messages compris."""
    out = [] if out is None else out
    try:
        fields = _pb_fields(buf)
    except ValueError:
        return out
    for _, v in fields:
        if isinstance(v, bytes) and v:
            try:
                out.append(v.decode("utf-8"))
            except UnicodeDecodeError:
                pass
            if depth < 8:
                _pb_strings(v, depth + 1, out)
    return out


def battlenet_installs():
    """Dossiers d'installation lus dans product.db de Battle.net (chemin + dossier de chaque version du jeu)."""
    base = os.environ.get("ProgramData") or os.environ.get("ALLUSERSPROFILE")
    if not base:
        return []
    try:
        with open(os.path.join(base, "Battle.net", "Agent", "product.db"), "rb") as f:
            data = f.read()
    except OSError:
        return []
    strings = _pb_strings(data)
    roots = [s for s in strings if re.match(r"^[A-Za-z]:[\\/]", s) and "\n" not in s]
    flavors = [s for s in strings if re.match(r"^_[a-z0-9]+_$", s)]
    out = []
    for r in dict.fromkeys(roots):
        for p in [os.path.normpath(os.path.join(r, fl)) for fl in dict.fromkeys(flavors)] + [os.path.normpath(r)]:
            if p not in out:
                out.append(p)
    return out


def running_dirs():
    """Dossiers des programmes lancés (le jeu, s'il tourne)."""
    if os.name != "nt":
        return []
    try:
        import ctypes
        from ctypes import wintypes
        k32, psapi = ctypes.WinDLL("kernel32"), ctypes.WinDLL("psapi")
        k32.OpenProcess.restype = wintypes.HANDLE
        k32.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
        k32.QueryFullProcessImageNameW.argtypes = (wintypes.HANDLE, wintypes.DWORD, wintypes.LPWSTR,
                                                   ctypes.POINTER(wintypes.DWORD))
        k32.CloseHandle.argtypes = (wintypes.HANDLE,)
        pids = (wintypes.DWORD * 8192)()
        got = wintypes.DWORD()
        if not psapi.EnumProcesses(pids, ctypes.sizeof(pids), ctypes.byref(got)):
            return []
        out = []
        for pid in pids[:got.value // ctypes.sizeof(wintypes.DWORD)]:
            h = k32.OpenProcess(0x1000, False, pid)          # PROCESS_QUERY_LIMITED_INFORMATION
            if not h:
                continue
            try:
                buf, size = ctypes.create_unicode_buffer(32768), wintypes.DWORD(32768)
                if k32.QueryFullProcessImageNameW(h, 0, buf, ctypes.byref(size)):
                    d = os.path.dirname(buf.value)
                    if d and d not in out:
                        out.append(d)
            finally:
                k32.CloseHandle(h)
        return out
    except (OSError, AttributeError, ValueError):
        return []


def disk_dirs(depth=5):
    """Dernier recours : dossiers des disques fixes, du moins profond au plus profond (sans Windows ni AppData)."""
    if os.name != "nt":
        return
    import collections
    import ctypes
    import string
    mask = ctypes.windll.kernel32.GetLogicalDrives()
    skip = {"windows", "appdata", "$recycle.bin", "system volume information", "programdata"}
    for i, letter in enumerate(string.ascii_uppercase):
        root = letter + ":\\"
        if not mask & (1 << i) or ctypes.windll.kernel32.GetDriveTypeW(root) != 3:   # 3 = disque fixe
            continue
        todo = collections.deque([(root, 0)])
        while todo:
            path, d = todo.popleft()
            yield path
            if d >= depth:
                continue
            try:
                with os.scandir(path) as it:
                    for e in it:
                        if e.name.lower() not in skip and not e.name.startswith((".", "$")) \
                                and e.is_dir(follow_symlinks=False):
                            todo.append((e.path, d + 1))
            except OSError:
                pass


def find_wow(deep=False):
    """Le dossier du jeu qui contient l'addon, ou "" ; deep : fouille aussi les disques (plus long)."""
    def best(paths):
        good = [p for p in paths if wow_ok(p)]
        # plusieurs versions du jeu avec l'addon : celle dont les sauvegardes de l'addon sont les plus récentes
        good.sort(key=lambda p: os.path.getmtime(find_savedvars(p)) if find_savedvars(p) else 0, reverse=True)
        return good[0] if good else ""

    found = best(battlenet_installs())
    if not found:
        found = best(running_dirs() + [os.path.dirname(d) for d in running_dirs()])
    if not found and deep:
        for p in disk_dirs():
            if wow_ok(p):
                found = p
                break
    return found


def resolve_wow(cfg, deep=False):
    """Dossier du jeu des réglages ; s'il ne contient pas l'addon, on le cherche et on enregistre ce qu'on trouve."""
    wow = (cfg.get("wow_path") or "").strip()
    if wow_ok(wow):
        return wow
    fixed = wow_fix(wow)
    found = fixed if wow_ok(fixed) else find_wow(deep)
    if found:
        cfg["wow_path"] = found
        disk = load_json(CONFIG_PATH, None)
        if isinstance(disk, dict):
            disk["wow_path"] = found
            save_json(CONFIG_PATH, disk)
        log("Dossier de WoW Forever trouvé tout seul : %s" % found)
        return found
    return wow


WOW_BAD = ("Dossier de WoW Forever incorrect : %s introuvable. Ouvre le Companion, clique « … » et choisis le "
           "dossier de la version du jeu où l'addon est installé." % ADDON_DIR)


def read_savedvars(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        text = f.read()
    return LuaParser(text).assignments().get("BrowzForeverDB") or {}


# ---------------------------------------------------------------- formats de l'addon
def parse_event(s):
    parts = s.split("^")
    if len(parts) < 7 or parts[0] != "1":
        return None
    items = {}
    for pair in parts[5].split(";"):
        m = re.match(r"^(\d+),(-?\d+)$", pair)
        if m:
            items[int(m.group(1))] = int(m.group(2))
    names = {}
    if len(parts) > 7:
        for entry in parts[7].split(";"):
            f = entry.split("=")
            if len(f) >= 2 and f[0].isdigit():
                names[f[0]] = {"n": f[1], "q": int(f[2]) if len(f) > 2 and f[2].isdigit() else None,
                               "c": int(f[3]) if len(f) > 3 and f[3].isdigit() else None}
    return {"id": parts[1], "who": parts[2], "t": int(parts[3]), "money": int(parts[4] or 0),
            "items": {str(k): v for k, v in items.items()}, "src": parts[6], "names": names}


def parse_card(s):
    """Fiche de personnage de l'addon : 1^nom^classe^niveau^grade^rôle^spé^discord^t^métiers^ilvl^équipement^rerolls
    (None si la fiche est abîmée)"""
    try:
        return _parse_card(s)
    except (ValueError, IndexError):
        return None


def _parse_card(s):
    f = s.split("^")
    if len(f) < 13 or f[0] != "1":
        return None
    profs = []
    for entry in filter(None, f[9].split(";")):
        p = entry.split("=")
        if len(p) >= 4:
            profs.append({"n": p[0], "lvl": int(p[1] or 0), "max": int(p[2] or 0), "main": p[3] == "1",
                          "spe": (p[4].strip() or None) if len(p) > 4 else None,
                          "sl": int(p[5]) if len(p) > 5 and p[5].isdigit() else None})
    gear = []
    for entry in filter(None, f[11].split(";")):
        m = re.match(r"^(\d+),(\d+)$", entry)
        if m:
            gear.append({"slot": int(m.group(1)), "id": int(m.group(2))})
    sets = []
    if len(f) > 13:
        for chunk in filter(None, f[13].split("!")):
            parts = chunk.split("@")
            items = []
            for pair in filter(None, (parts[2] if len(parts) > 2 else "").split(":")):
                m = re.match(r"^(\d+),(\d+)$", pair)
                if m:
                    items.append({"slot": int(m.group(1)), "id": int(m.group(2))})
            sets.append({"name": parts[0].strip(), "spec": (parts[1].strip() or None) if len(parts) > 1 else None,
                         "items": items})
    talents = None
    if len(f) > 14 and f[14].strip():
        t = f[14].split("@")
        chosen = []
        for entry in filter(None, (t[2] if len(t) > 2 else "").split(":")):
            m = re.match(r"^(\d+)\.(\d+)\.(\d+)$", entry)
            if m:
                chosen.append([int(m.group(1)), int(m.group(2)), int(m.group(3))])
        talents = {"key": t[0], "loadout": (" ".join(t[1].split()) or None) if len(t) > 1 else None, "chosen": chosen,
                   "import": (t[3].strip() or None) if len(t) > 3 else None,
                   "tf": (t[4].strip() or None) if len(t) > 4 else None}
        saved = []
        for entry in filter(None, (f[15] if len(f) > 15 else "").split("!")):
            x = entry.split("@")
            ch = []
            for c in filter(None, (x[1] if len(x) > 1 else "").split(":")):
                m = re.match(r"^(\d+)\.(\d+)\.(\d+)$", c)
                if m:
                    ch.append([int(m.group(1)), int(m.group(2)), int(m.group(3))])
            saved.append({"name": " ".join(x[0].split()) or "Configuration", "chosen": ch,
                          "import": (x[2].strip() or None) if len(x) > 2 else None,
                          "selected": len(x) > 3 and x[3] == "1", "tf": (x[4].strip() or None) if len(x) > 4 else None})
        talents["saved"] = saved
    return {"name": f[1], "class": f[2] or None, "level": int(f[3] or 0), "rank": f[4] or None,
            "role": f[5] or None, "spec": f[6].strip() or None, "discord": f[7].strip() or None,
            "t": int(f[8] or 0), "profs": profs, "ilvl": int(f[10] or 0) or None,
            "gear": gear, "alts": [a for a in f[12].split("&") if a], "sets": sets, "talents": talents}


def parse_request(s):
    """Demande de retrait : 1^id^demandeur^heure^id,n;…^explication^statut^officier^décision^modif"""
    f = s.split("^")
    if len(f) < 10 or f[0] != "1":
        return None
    items = {}
    for pair in filter(None, f[4].split(";")):
        m = re.match(r"^(\d+),(\d+)$", pair)
        if m:
            items[m.group(1)] = int(m.group(2))
    try:
        return {"id": f[1], "who": f[2], "t": int(f[3] or 0), "items": items, "why": f[5].strip() or None,
                "status": f[6], "by": f[7].strip() or None, "at": int(f[8] or 0), "upd": int(f[9] or 0),
                "title": (f[10].strip() or None) if len(f) > 10 else None}
    except ValueError:
        return None


def parse_order(s):
    """Commande de craft : 1^id^demandeur^heure^métier^recette^quantité^explication^statut^artisan^commission^modif^note^pièce
    (pièce = « emplacement:objet » pour un enchantement)"""
    f = s.split("^")
    if len(f) < 12 or f[0] != "1":
        return None
    try:
        return {"id": f[1], "who": f[2], "t": int(f[3] or 0), "prof": int(f[4] or 0), "recipe": int(f[5] or 0),
                "qty": int(f[6] or 1), "why": f[7].strip() or None, "status": f[8], "crafter": f[9].strip() or None,
                "fee": int(f[10] or 0), "upd": int(f[11] or 0), "note": (f[12].strip() or None) if len(f) > 12 else None,
                "piece": (f[13].strip() or None) if len(f) > 13 else None,
                "title": (f[14].strip() or None) if len(f) > 14 else None}
    except ValueError:
        return None


def parse_crafter(s):
    """Recettes apprises : 1^nom^métier^niveau^heure^id;id…"""
    f = s.split("^")
    if len(f) < 6 or f[0] != "1":
        return None
    try:
        return {"name": f[1], "prof": int(f[2] or 0), "s": int(f[3] or 0), "t": int(f[4] or 0),
                "ids": [int(x) for x in f[5].split(";") if x.isdigit()]}
    except ValueError:
        return None


def parse_layout(s):
    """Forme d'un arbre de talents : 1^clé^spé^nœud;nœud… (nœud = id,x,y,max,type,liens/…,sort[p]/…)"""
    f = s.split("^")
    if len(f) < 4 or f[0] != "1":
        return None
    nodes = []
    for entry in filter(None, f[3].split(";")):
        p = entry.split(",")
        if len(p) < 7:
            continue
        try:
            spells = []
            for sp in filter(None, p[6].split("/")):
                spells.append([int(sp.rstrip("p")), sp.endswith("p")])
            nodes.append({"id": int(p[0]), "x": int(p[1]), "y": int(p[2]), "max": int(p[3] or 1), "type": int(p[4] or 0),
                          "edges": [int(e) for e in p[5].split("/") if e], "spells": spells})
        except ValueError:
            continue
    if not nodes:
        return None
    return {"key": f[1], "spec": int(f[2] or 0), "nodes": nodes}


def bank_to_json(bank):
    """Photo de banque de l'addon -> JSON simple pour le bot."""
    if not isinstance(bank, dict):
        return None
    tabs0 = bank.get("tabs") or []
    first = (tabs0[0] if isinstance(tabs0, list) and tabs0 else None)
    if isinstance(first, dict) and "slots" not in first:
        return None  # ancien format (addon v0.1) : ignoré
    tabs = []
    raw_tabs = bank.get("tabs") or []
    if isinstance(raw_tabs, dict):
        raw_tabs = [raw_tabs[k] for k in sorted(raw_tabs)]
    for tab in raw_tabs:
        slots = tab.get("slots") or {}
        if isinstance(slots, list):
            slots = {i + 1: v for i, v in enumerate(slots) if v}
        tabs.append({
            "name": tab.get("name"),
            "viewable": bool(tab.get("viewable")),
            "slots": {str(k): {"id": v.get("id"), "n": v.get("n")} for k, v in slots.items() if isinstance(v, dict)},
        })
    return {"time": bank.get("time"), "scanner": bank.get("scanner"), "money": bank.get("money", 0), "tabs": tabs}


# ---------------------------------------------------------------- suivi du journal de chat
# Seules les lignes ENVOYÉES par ce client comptent (« À X : » / « To X: ») : un chuchotement
# reçu d'un autre joueur ne peut donc pas fabriquer un faux passage au coffre.
LINE_RE = re.compile(r"^(\d+/\d+ [\d:.]+)\s+(?:À|To) .+?[\s\u00a0]*:\s*(BRWZ1 .*)$")


class ChatTail:
    def __init__(self, path, state):
        self.path = path
        self.state = state
        # morceaux en attente, gardés dans etat.json : un redémarrage du client au milieu d'un
        # envoi ne perd plus le message (les lignes déjà lues ne sont pas relues)
        self.parts = {tuple(k.split("|", 1)): {"n": v["n"], "t": v.get("t"),
                                                "got": {int(i): d for i, d in v["got"].items()}}
                      for k, v in state.get("morceaux", {}).items()}
        self.seen = set(state.get("vus", []))

    def poll(self):
        """Renvoie la liste des passages complets trouvés depuis le dernier appel."""
        out = []
        try:
            size = os.path.getsize(self.path)
        except OSError:
            return out
        offset = self.state.get("chatlog_offset", None)
        if offset is None:
            offset = 0 if self.state.get("lire_journal_depuis_debut") else size
        if size < offset:  # nouveau fichier (le jeu l'a recréé)
            offset = 0
        if size == offset:
            self.state["chatlog_offset"] = offset
            return out
        with open(self.path, "rb") as f:
            f.seek(offset)
            data = f.read(size - offset)
        # on ne traite que les lignes complètes
        cut = data.rfind(b"\n")
        if cut < 0:
            return out
        self.state["chatlog_offset"] = offset + cut + 1
        self.state.pop("lire_journal_depuis_debut", None)
        for raw in data[:cut].split(b"\n"):
            if b"BRWZ1" not in raw:
                continue
            line = raw.decode("utf-8", errors="replace").rstrip("\r")
            m = LINE_RE.match(line)
            if not m:
                continue
            fields = m.group(2).split(" ", 5)
            if len(fields) < 6:
                continue
            _, kind, seq, i, n, payload = fields
            try:
                i, n = int(i), int(n)
            except ValueError:
                continue
            # l'heure de la ligne fait partie de la clé : après un /reload, l'addon renumérote ses messages, et une
            # ligne nouvelle qui commence comme une ancienne n'est plus prise pour un doublon
            k = "%s|%s|%s|%s|%s" % (m.group(1), kind, seq, i, payload[:40])
            if k in self.seen:
                continue
            self.seen.add(k)
            t = line_time(m.group(1))
            p = self.parts.get((kind, seq))
            # morceaux d'un AUTRE message au même numéro (envoi resté incomplet, /reload entre-temps) : nombre de
            # morceaux différent, morceau déjà reçu, ou trop éloigné dans le temps → on repart de zéro
            if p and (p["n"] != n or i in p["got"]
                      or (t is not None and p.get("t") is not None and abs(t - p["t"]) > 60 + 2 * n)):
                p = None
            if p is None:
                p = self.parts[(kind, seq)] = {"n": n, "t": t, "got": {}}
            p["got"][i] = payload
            if all(j in p["got"] for j in range(1, n + 1)):
                del self.parts[(kind, seq)]
                full = "".join(p["got"][j] for j in range(1, n + 1))
                try:
                    found = parse_line(kind, full)
                except Exception as err:     # un message abîmé ne doit jamais arrêter le client
                    log("Message %s illisible, ignoré : %s" % (kind, err))
                    found = None
                if found:
                    out.append(found)
        self.state["vus"] = list(self.seen)[-500:]
        self.state["morceaux"] = {"%s|%s" % k: {"n": v["n"], "t": v.get("t"),
                                                "got": {str(i): d for i, d in v["got"].items()}}
                                  for k, v in list(self.parts.items())[-50:]}
        return out


PARSERS = {}   # rempli après la définition des fonctions de lecture (voir plus bas)


def parse_line(kind, full):
    """Message complet du pont → (type, données), ou None (type inconnu ou message abîmé)."""
    fn = PARSERS.get(kind)
    data = fn(full) if fn else None
    return (kind, data) if data else None


def line_time(stamp):
    """« 12/3 23:31:55.746 » → secondes (pour comparer deux lignes proches ; l'année n'est pas dans le journal)."""
    mt = re.match(r"^(\d+)/(\d+) (\d+):(\d+):(\d+)", stamp or "")
    if not mt:
        return None
    mo, d, h, mi, se = (int(x) for x in mt.groups())
    return (((mo * 31 + d) * 24 + h) * 60 + mi) * 60 + se


PARSERS.update({"E": parse_event, "C": parse_card, "R": parse_request, "T": parse_layout, "O": parse_order,
                "W": parse_crafter})


# ---------------------------------------------------------------- envoi au bot
class Sender:
    def __init__(self, cfg, state, test):
        self.cfg, self.state, self.test = cfg, state, test
        self.bad_key = False       # le bot a refusé la clé : on redemandera la clé (fenêtre de réglages)
        self.pending = state.setdefault("en_attente", [])
        self.fails = 0             # échecs de suite pour joindre le bot (au 3e, on cherche une adresse publiée)

    def ok(self):
        self.fails = 0
        STATUS["ok_t"] = int(time.time())

    def failed(self, err):
        self.fails += 1
        STATUS["err"], STATUS["err_t"] = str(getattr(err, "reason", err)), int(time.time())

    def push(self, kind, payload):
        self.pending.append({"kind": kind, "payload": payload})
        if len(self.pending) > 300:          # bot injoignable longtemps : on garde les 300 derniers envois
            del self.pending[:len(self.pending) - 300]

    def flush(self):
        STATUS["pending"] = len(self.pending)
        try:
            self._flush()
        finally:
            STATUS["pending"] = len(self.pending)
            STATUS["bad_key"] = self.bad_key

    def _flush(self):
        if not self.pending:
            return
        if not self.test and FROZEN and not configured(self.cfg):
            return       # pas encore réglé : on garde les envois pour plus tard
        if self.test or not (self.cfg.get("bot_url") or self.cfg.get("webhook_url")):
            for p in self.pending:
                pl = p["payload"]
                if p["kind"] == "events":
                    for e in pl:
                        log("[TEST] passage : %s, or %+d, objets %s (%s)" % (e["who"], e["money"], e["items"], e["src"]))
                elif p["kind"] == "bank":
                    nb = sum(len(t["slots"]) for t in pl["tabs"])
                    log("[TEST] photo de banque : %d onglet(s), %d cases, or %d, scan de %s"
                        % (len(pl["tabs"]), nb, pl["money"], pl["scanner"]))
                elif p["kind"] == "chars":
                    for c in pl.values():
                        log("[TEST] fiche : %s (%s %s), métiers : %s, Discord : %s" % (
                            c["name"], c.get("class"), c.get("level"),
                            ", ".join("%s %s%s" % (x["n"], x["lvl"], " (" + x["spe"] + ")" if x.get("spe") else "") for x in c["profs"]),
                            c.get("discord")))
                elif p["kind"] == "requests":
                    for r in pl.values():
                        log("[TEST] demande %s de %s : %s (%s)" % (r["id"], r["who"], r["items"], r["status"]))
                elif p["kind"] == "layouts":
                    for lay in pl.values():
                        log("[TEST] arbre de talents %s : %d talents" % (lay["key"], len(lay["nodes"])))
                elif p["kind"] == "roster":
                    log("[TEST] liste de guilde : %d membres" % len(pl["members"]))
                elif p["kind"] == "items":
                    log("[TEST] catalogue : %d objets connus" % len(pl))
                elif p["kind"] == "logs":
                    nb = sum(len(t) for t in pl.get("tabs", []))
                    log("[TEST] journaux : %d lignes objets, %d lignes or" % (nb, len(pl.get("money", []))))
            self.pending.clear()
            return
        if self.cfg.get("webhook_url"):
            return self._flush_webhook()
        url = self.cfg["bot_url"].rstrip("/") + "/api/ingest"
        while self.pending:
            body = json.dumps({"cle": self.cfg.get("cle_guilde", ""), **self.pending[0]}).encode("utf-8")
            req = urllib.request.Request(url, data=body, headers={"Content-Type": "application/json"})
            try:
                with urllib.request.urlopen(req, timeout=15) as r:
                    r.read()
                self.pending.pop(0)
                self.ok()
                self.bad_key = False
            except urllib.error.HTTPError as e:
                self.ok()          # le bot répond (même s'il refuse)
                if e.code == 403:
                    log("Le bot refuse la clé de pont (clé fausse ou retirée) : tape /browz cle sur Discord.")
                    self.bad_key = True
                else:
                    log("Bot : erreur %s, nouvel essai plus tard." % e.code)
                return
            except (urllib.error.URLError, OSError) as e:
                self.failed(e)
                log("Bot injoignable (%s) : nouvel essai plus tard, %d envoi(s) en attente." % (e, len(self.pending)))
                return


    def _flush_webhook(self):
        """Poste chaque envoi en pièce jointe JSON dans le salon caché ; le bot la lit puis l'efface."""
        url = self.cfg["webhook_url"].split("?")[0] + "?wait=true"
        if self.cfg.get("fil_id"):   # envoi dans un fil privé (pas de salon en plus)
            url += "&thread_id=%s" % str(self.cfg["fil_id"]).strip()
        while self.pending:
            item = self.pending[0]
            data = json.dumps({"cle": self.cfg.get("cle_guilde", ""), **item}, ensure_ascii=False).encode("utf-8")
            boundary = "----browz%d" % int(time.time() * 1000)
            meta = json.dumps({"content": "📦 %s" % item["kind"], "username": "Browz pont",
                               "attachments": [{"id": 0, "filename": "donnees.json"}]})
            body = b"".join([
                ("--%s\r\nContent-Disposition: form-data; name=\"payload_json\"\r\n"
                 "Content-Type: application/json\r\n\r\n" % boundary).encode(), meta.encode("utf-8"), b"\r\n",
                ("--%s\r\nContent-Disposition: form-data; name=\"files[0]\"; filename=\"donnees.json\"\r\n"
                 "Content-Type: application/json\r\n\r\n" % boundary).encode(), data, b"\r\n",
                ("--%s--\r\n" % boundary).encode(),
            ])
            req = urllib.request.Request(url, data=body, headers={
                "Content-Type": "multipart/form-data; boundary=%s" % boundary, "User-Agent": "BrowzClient (1.0)"})
            try:
                with urllib.request.urlopen(req, timeout=20) as r:
                    r.read()
                self.pending.pop(0)
                time.sleep(0.5)
            except urllib.error.HTTPError as e:
                if e.code == 429:   # trop d'envois : Discord indique combien attendre
                    try:
                        wait = float(json.loads(e.read().decode()).get("retry_after", 2))
                    except (ValueError, OSError):
                        wait = 2
                    time.sleep(min(wait, 30))
                    continue
                log("Discord refuse l'envoi (erreur %s) : vérifie webhook_url. %d envoi(s) en attente." % (e.code, len(self.pending)))
                return
            except (urllib.error.URLError, OSError) as e:
                log("Discord injoignable (%s) : nouvel essai plus tard, %d envoi(s) en attente." % (e, len(self.pending)))
                return


# ---------------------------------------------------------------- boucle principale
def normalize_logs(logs):
    if not isinstance(logs, dict):
        return None
    tabs = logs.get("tabs") or []
    if isinstance(tabs, dict):
        tabs = [tabs[k] for k in sorted(tabs)]
    return {"time": logs.get("time"), "reader": logs.get("reader"),
            "tabs": [t if isinstance(t, list) else [] for t in tabs], "money": logs.get("money") or []}


def outbox_events(db):
    evs = []
    for _, it in (db.get("outbox") or {}).items():
        ev = parse_event(it.get("data", "")) if isinstance(it, dict) else None
        if ev:
            evs.append(ev)
    return evs


# ---------------------------------------------------------------- demandes faites sur Discord -> jeu
# Le bot ne peut pas parler au jeu. Le client écrit les demandes Discord dans un fichier Lua de l'addon
# (Inbox.lua), que le jeu lit à la connexion ou au /reload ; l'addon les propose ensuite au joueur concerné.
def lua_str(v):
    return '"' + str(v).replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ").replace("\t", "\\t") + '"'


def write_inbox(wow, inbox, state, paused=False):
    reqs, decisions = inbox.get("requests") or [], inbox.get("decisions") or []
    rows = []
    for r in reqs:
        items = ", ".join("[%d] = %d" % (int(k), int(v)) for k, v in (r.get("items") or {}).items() if str(k).isdigit())
        rows.append("    { id = %s, who = %s, t = %d, upd = %d, why = %s, decision = %s, by = %s, at = %d, items = { %s } },"
                    % (lua_str(r["id"]), lua_str(r.get("who", "")), int(r.get("t") or 0), int(r.get("upd") or 0),
                       lua_str(r.get("why") or ""), lua_str(r.get("decision") or ""), lua_str(r.get("by") or ""),
                       int(r.get("at") or 0), items))
    drows = ["    { id = %s, status = %s, by = %s, at = %d },"
             % (lua_str(d["id"]), lua_str(d.get("status", "")), lua_str(d.get("by") or ""), int(d.get("at") or 0))
             for d in decisions if d.get("id")]
    orows = ["    %s," % lua_str(o) for o in (inbox.get("orders") or []) if isinstance(o, str)]
    # tout ce que le bot connaît (demandes, commandes, recettes, photo de la banque) : le jeu garde le plus récent,
    # donc un membre seul en jeu est à jour dès sa connexion
    rrows = ["    %s," % lua_str(x) for x in (inbox.get("relay") or []) if isinstance(x, str) and "\t" in x]
    body = ("\n".join(rows) + "\n--\n" + "\n".join(drows) + "\n--\n" + "\n".join(orows) + "\n--\n" + "\n".join(rrows)
            + ("\n--pause" if paused else ""))
    text = ("-- Écrit par le client Browz Forever (pont) : demandes, décisions et commandes faites sur Discord. "
            "Ne pas modifier.\n"
            "BrowzForeverInbox = {\n  t = %d,\n  client = %d,\n  paused = %s,\n  requests = {\n%s\n  },\n  decisions = {\n%s\n  },\n"
            "  orders = {\n%s\n  },\n  relay = {\n%s\n  },\n}\n"
            % (int(time.time()), CLIENT_VERSION, "true" if paused else "false", "\n".join(rows), "\n".join(drows),
               "\n".join(orows), "\n".join(rrows)))
    folder = os.path.join(wow, "Interface", "AddOns", "BrowzForever_Inbox")
    path = os.path.join(folder, "Inbox.lua")
    # réécrit si le contenu change, si le fichier a été remplacé (mise à jour de l'addon), et au moins toutes les
    # 12 h : la date « t » dit à l'addon que le client tourne sur ce PC (pont activé tout seul)
    try:
        with open(path, encoding="utf-8") as f:
            on_disk = f.read()
    except OSError:
        on_disk = ""
    if (state.get("inbox_body") == body and "client = %d" % CLIENT_VERSION in on_disk
            and time.time() - state.get("inbox_write_t", 0) < 12 * 3600):
        return
    # addon séparé « BrowzForever_Inbox » : une mise à jour de BrowzForever (CurseForge) ne l'efface pas
    if not os.path.isdir(os.path.join(wow, "Interface", "AddOns", "BrowzForever")):
        return
    toc = os.path.join(folder, "BrowzForever_Inbox.toc")
    if not os.path.exists(toc):
        os.makedirs(folder, exist_ok=True)
        with open(toc, "w", encoding="utf-8") as f:
            f.write("## Interface: 16001\n## Title: Browz Forever (boîte de réception)\n"
                    "## Notes: Écrit par le client pont : demandes et commandes faites sur Discord. Ne pas modifier.\n"
                    "## Author: Bellock (Guillaume Clerc)\n## IconTexture: Interface\\Icons\\Achievement_GuildPerk_MobileBanking\nInbox.lua\n")
        log("Addon « BrowzForever_Inbox » créé : redémarre complètement le jeu une fois pour qu'il le voie.")
        state.pop("inbox_body", None)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(text)
    os.replace(tmp, path)
    changed = state.get("inbox_body") != body
    state["inbox_body"] = body
    state["inbox_write_t"] = time.time()
    if changed and (rows or drows or orows):
        log("%d demande(s), %d décision(s) et %d commande(s) Discord prêtes pour le jeu (lues au prochain /reload)."
            % (len(rows), len(drows), len(orows)))


def fetch_inbox(cfg, sender):
    url = cfg.get("bot_url")
    if not url or not cfg.get("cle_guilde"):
        return None
    try:
        q = urllib.parse.urlencode({"cle": cfg.get("cle_guilde", "")})
        with urllib.request.urlopen(url.rstrip("/") + "/api/inbox?" + q, timeout=15) as r:
            data = json.loads(r.read().decode("utf-8"))
        sender.ok()
        sender.bad_key = STATUS["bad_key"] = False
        return data if data.get("ok") else None
    except urllib.error.HTTPError as e:
        sender.ok()
        if e.code == 403:
            sender.bad_key = True
            STATUS["bad_key"] = True
        return None
    except (urllib.error.URLError, OSError) as e:
        sender.failed(e)
        return None
    except ValueError:
        return None


def same_file(a, b):
    """Même fichier, quelle que soit l'écriture du chemin (majuscules, nom court Windows, lien…)."""
    try:
        if os.path.exists(a) and os.path.exists(b):
            return os.path.samefile(a, b)
    except OSError:
        pass
    return os.path.normcase(os.path.realpath(a)) == os.path.normcase(os.path.realpath(b))


def installed_exe():
    base = os.environ.get("LOCALAPPDATA")
    return os.path.join(base, "BrowzForever", "Client", "BrowzClient.exe") if base else None


def main():
    # un exe lancé ailleurs que dans le dossier d'installation (téléchargements, dossier de fabrication…) avait ses
    # propres réglages et remplaçait le vrai client : on lance plutôt le client installé
    inst = installed_exe()
    # « --client » = relance interne (bouton « Redémarrer le client », mise à jour) : le client démarre ici même.
    # Avant, une relance sans argument passait par cette redirection quand le chemin de l'exe était écrit autrement
    # que celui du dossier d'installation (nom court, dossier redirigé…) : chaque clic ouvrait une nouvelle fenêtre.
    if FROZEN and inst and "--ici" not in sys.argv and "--client" not in sys.argv and not same_file(sys.executable, inst):
        if not os.path.exists(inst):     # exe téléchargé lancé pour la première fois : il s'installe
            try:
                self_install(inst)
            except OSError as e:
                log("Installation impossible (%s)." % e)
                try:
                    import ctypes
                    ctypes.windll.user32.MessageBoxW(None, "Installation impossible : %s" % e, APP_NAME, 0x10)
                except Exception:
                    pass
            return
        import subprocess
        # exe téléchargé relancé à la main : on ouvre la fenêtre Companion du client installé
        subprocess.Popen([inst, *(sys.argv[1:] or ["--config"])], cwd=os.path.dirname(inst), close_fds=True,
                         env=fresh_env())
        return
    if "--config" in sys.argv:
        # raccourci du bureau : ce processus est la fenêtre ; c'est elle qui démarre le client s'il ne tourne pas
        settings_window()
        return
    test = "--test" in sys.argv
    asked_key = False
    lock = single_instance()
    if lock is None:
        # un client tourne déjà : on lui demande de s'arrêter et on prend sa place (relancer l'exe = redémarrer
        # le client, et vérifier les mises à jour, sans passer par le Gestionnaire des tâches)
        ask_running_client_to_stop()
        for _ in range(20):
            time.sleep(0.5)
            lock = single_instance()
            if lock is not None:
                break
    if lock is None:
        log("Un client Browz tourne déjà et ne répond pas : celui-ci s'arrête.")
        return
    if FROZEN:
        try:
            if os.path.exists(sys.executable + ".old"):
                os.remove(sys.executable + ".old")
        except OSError:
            pass
    log("%s v%d." % (APP_NAME, CLIENT_VERSION))
    check_update(lock)
    cfg = load_config()
    cfg_mtime = os.path.getmtime(CONFIG_PATH) if os.path.exists(CONFIG_PATH) else 0
    if FROZEN and not configured(cfg):
        open_settings()           # première fois : la fenêtre s'ouvre, le client tourne déjà derrière
    state = load_json(STATE_PATH, {})
    if FROZEN and state.get("raccourcis") != 2:
        state["raccourcis"] = 2
        companion_shortcut()
    state["maj_t"] = time.time()      # la vérification de mise à jour vient d'être faite au démarrage
    state.pop("lire_journal_depuis_debut", None)
    if "--depuis-debut" in sys.argv:
        state.pop("chatlog_offset", None)
        state["lire_journal_depuis_debut"] = True
    wow = resolve_wow(cfg, deep=True)
    STATUS["wow"], STATUS["wow_ok"] = wow, wow_ok(wow)
    if not STATUS["wow_ok"]:
        log(WOW_BAD + " (dossier actuel : %s)" % (wow or "aucun"))
    chat = ChatTail(os.path.join(wow, "Logs", "WoWChatLog.txt"), state)
    sender = Sender(cfg, state, test)
    STATUS["bot_url"] = cfg.get("bot_url") or ""
    STATUS["pending"] = len(sender.pending)
    sv_path = find_savedvars(wow)
    sv_mtime = state.get("sv_mtime", 0)
    sent_ids = set(state.get("passages_envoyes", []))
    log("Browz Forever — client pont %s. Dossier : %s" % ("(MODE TEST)" if test else "", wow))
    game = GameWatch(wow)
    game.find()
    game.hook()
    start_tray()
    STATUS["addon_last"] = latest_addon_version()
    state["inbox_t"] = 0                 # boîte de réception à jour dès le démarrage, même jeu fermé
    last_inbox, inbox_paused = None, False
    if not sv_path:
        log("BrowzForever.lua introuvable pour l'instant (il apparaît après un /reload avec l'addon).")
    once = "--une-fois" in sys.argv

    while True:
        if STATUS["paused"]:
            # en pause : l'addon le saura au prochain /reload (il ne se déclare plus « pont »)
            if last_inbox is not None and not inbox_paused:
                try:
                    write_inbox(wow, last_inbox, state, paused=True)
                    inbox_paused = True
                except OSError as e:
                    log("Inbox.lua impossible à écrire (%s)." % e)
            WAKE.wait()
            WAKE.clear()
            continue
        if inbox_paused:            # reprise : boîte de réception réécrite sans la pause
            inbox_paused = False
            state["inbox_t"] = 0
        if game.seen and not STATUS["wow_ok"] and wow_ok(game.seen[1]):
            disk = load_json(CONFIG_PATH, None)          # jeu lancé depuis le bon dossier : on le retient
            if isinstance(disk, dict):
                disk["wow_path"] = game.seen[1]
                save_json(CONFIG_PATH, disk)
                log("Dossier de WoW Forever trouvé au lancement du jeu : %s" % game.seen[1])
        playing = game.running()
        if playing != STATUS["game"]:
            STATUS["game"] = playing
            if game.available:
                log("Jeu lancé : le client se réveille." if playing else "Jeu fermé : le client se met en veille.")
            if playing:
                state["inbox_t"] = 0             # demandes Discord prêtes avant l'entrée en jeu
            tray_refresh()
        # 1) journal de chat
        found = chat.poll()
        evs = [x for k, x in found if k == "E" and x["id"] not in sent_ids]
        if evs:
            sender.push("events", evs)
            sent_ids.update(e["id"] for e in evs)
        cards = {x["name"]: x for k, x in found if k == "C"}
        if cards:
            sender.push("chars", cards)
        reqs = {x["id"]: x for k, x in found if k == "R"}
        if reqs:
            sender.push("requests", reqs)
        lays = {x["key"]: x for k, x in found if k == "T"}
        if lays:
            sender.push("layouts", lays)
        orders = {x["id"]: x for k, x in found if k == "O"}
        if orders:
            sender.push("orders", orders)
        crafts = ["%s|%d" % (x["name"], x["prof"]) for k, x in found if k == "W"]
        if crafts:
            sender.push("crafters", {key: x for key, x in zip(crafts, [x for k, x in found if k == "W"])})
        # 2) SavedVariables (après /reload, déconnexion ou sortie du jeu)
        sv_path = sv_path or find_savedvars(wow)
        if sv_path and os.path.getmtime(sv_path) > sv_mtime:
            try:
                db = read_savedvars(sv_path)
                sv_mtime = os.path.getmtime(sv_path)
                state["sv_mtime"] = sv_mtime
                bank = bank_to_json(db.get("bank"))
                if bank:
                    sender.push("bank", bank)
                cat = db.get("items") or {}
                if isinstance(cat, dict) and cat:
                    sender.push("items", {str(k): {"n": v.get("n"), "q": v.get("q"), "c": v.get("c"), "i": v.get("i")}
                                          for k, v in cat.items() if isinstance(v, dict) and v.get("n")})
                elif isinstance(cat, list) and cat:
                    sender.push("items", {str(i + 1): v for i, v in enumerate(cat) if isinstance(v, dict) and v.get("n")})
                cards = {}
                for _, it in (db.get("cards") or {}).items():
                    card = parse_card(it.get("data", "")) if isinstance(it, dict) else None
                    if card:
                        cards[card["name"]] = card
                if cards:
                    sender.push("chars", cards)
                reqs = {}
                for rid, it in (db.get("requests") or {}).items():
                    if isinstance(it, dict) and it.get("id"):
                        items = it.get("items") or {}
                        if isinstance(items, list):
                            items = {str(i + 1): n for i, n in enumerate(items) if n}
                        reqs[it["id"]] = {"id": it["id"], "who": it.get("who"), "t": it.get("t") or 0,
                                          "items": {str(k): v for k, v in items.items()}, "why": it.get("why"),
                                          "status": it.get("status"), "by": it.get("by"), "at": it.get("at") or 0,
                                          "upd": it.get("upd") or 0}
                if reqs:
                    sender.push("requests", reqs)
                lays = {}
                for _, it in (db.get("layouts") or {}).items():
                    lay = parse_layout(it.get("data", "")) if isinstance(it, dict) else None
                    if lay:
                        lays[lay["key"]] = lay
                if lays:   # renvoyés à chaque lecture (quelques Ko) : le bot les a toujours
                    sender.push("layouts", lays)
                orders = {}
                for _, it in (db.get("orders") or {}).items():
                    if isinstance(it, dict) and it.get("id"):
                        orders[it["id"]] = {"id": it["id"], "who": it.get("who"), "t": it.get("t") or 0,
                                            "prof": it.get("prof") or 0, "recipe": it.get("recipe") or 0,
                                            "qty": it.get("qty") or 1, "why": it.get("why"), "status": it.get("status"),
                                            "crafter": it.get("crafter"), "fee": it.get("fee") or 0,
                                            "upd": it.get("upd") or 0, "note": it.get("note"), "piece": it.get("piece")}
                if orders:
                    sender.push("orders", orders)
                crafts = {}
                for name, c in (db.get("crafters") or {}).items():
                    if not isinstance(c, dict):
                        continue
                    for prof, p in (c.get("profs") or {}).items():
                        if isinstance(p, dict):
                            ids = [int(x) for x in str(p.get("ids") or "").split(";") if x.isdigit()]
                            crafts["%s|%s" % (name, prof)] = {"name": name, "prof": int(prof), "s": p.get("s") or 0,
                                                              "t": p.get("t") or 0, "ids": ids}
                if crafts:
                    sender.push("crafters", crafts)
                gprofs = db.get("guildProfs") or {}
                if isinstance(gprofs, dict) and gprofs:
                    sender.push("guild_profs", {n: [int(k) for k in (v or {}).keys() if str(k).isdigit()]
                                                for n, v in gprofs.items() if isinstance(v, dict)})
                roster = db.get("roster")
                if isinstance(roster, dict) and isinstance(roster.get("members"), dict):
                    sender.push("roster", {"t": roster.get("t"), "members": roster["members"]})
                logs = normalize_logs(db.get("logs"))
                if logs:
                    sender.push("logs", logs)
                evs = [e for e in outbox_events(db) if e["id"] not in sent_ids]
                if evs:
                    sender.push("events", evs)
                    sent_ids.update(e["id"] for e in evs)
            except (OSError, ValueError) as e:
                log("Lecture des SavedVariables impossible pour l'instant (%s)." % e)
        # réglages modifiés (fenêtre Companion) : pris en compte tout de suite, sans redémarrer
        try:
            m = os.path.getmtime(CONFIG_PATH)
        except OSError:
            m = cfg_mtime
        if m != cfg_mtime:
            cfg_mtime = m
            new = load_json(CONFIG_PATH, None)
            if isinstance(new, dict):
                changed = new.get("bot_url") != cfg.get("bot_url") or new.get("cle_guilde") != cfg.get("cle_guilde")
                cfg.clear()
                cfg.update(new)
                STATUS["bot_url"] = cfg.get("bot_url") or ""
                if changed:
                    log("Réglages modifiés : adresse %s." % cfg.get("bot_url"))
                    sender.fails, sender.bad_key = 0, False
                    STATUS.update(err="", err_t=0, ok_t=0, bad_key=False)
                    state["inbox_t"] = 0          # on vérifie tout de suite que le bot répond
                if (cfg.get("wow_path") or "") != wow:
                    save_json(STATE_PATH, state)
                    restart_self(lock, "Dossier de WoW modifié : redémarrage du client.")
        sender.flush()
        if sender.bad_key and FROZEN and not asked_key:
            asked_key = True          # une seule fois par lancement : la fenêtre ne revient pas en boucle
            open_settings()
        # bot injoignable plusieurs fois de suite : Bellock a peut-être publié une nouvelle adresse
        if sender.fails >= 3 and (sender.fails - 3) % 20 == 0 and sender.fails != state.get("_adresse_vue"):
            state["_adresse_vue"] = sender.fails
            if adopt_published_address(cfg):
                cfg_mtime = os.path.getmtime(CONFIG_PATH)
                STATUS["bot_url"] = cfg["bot_url"]
                sender.fails = 0
                state["inbox_t"] = 0
        if time.time() - state.get("maj_t", 0) > 6 * 3600:   # nouvelle version ? (toutes les 6 h)
            state["maj_t"] = time.time()
            check_update(lock)
            STATUS["addon_last"] = latest_addon_version() or STATUS["addon_last"]
        if not STATUS["wow_ok"]:
            if wow_ok(wow):
                STATUS["wow_ok"] = True
                log("Addon BrowzForever trouvé dans %s." % wow)
            else:
                resolve_wow(cfg)      # trouvé : réglages enregistrés, le client redémarre (voir plus haut)
        if not test and (playing or not state.get("inbox_t")) and time.time() - state.get("inbox_t", 0) > 60:
            state["inbox_t"] = time.time()
            inbox = fetch_inbox(cfg, sender)
            if inbox is not None:
                last_inbox = inbox
                try:
                    write_inbox(wow, inbox, state)
                except OSError as e:
                    log("Inbox.lua impossible à écrire (%s)." % e)
        if not sender.fails:
            state.pop("_adresse_vue", None)
        state["passages_envoyes"] = list(sent_ids)[-1000:]
        save_json(STATE_PATH, state)
        if once:
            break
        if playing:
            timeout = POLL_SECONDS          # jeu lancé : on suit le journal de chat
        else:
            # veille : seulement la prochaine recherche de mise à jour, ou un envoi resté en attente
            timeout = max(1, state.get("maj_t", 0) + 6 * 3600 - time.time())
            if sender.pending:
                timeout = min(timeout, 60)
        WAKE.wait(timeout)
        WAKE.clear()


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        log("Arrêt.")
