#!/usr/bin/env python3
"""Real servers of the kinds a viewer can add, on this Mac only, each holding every kind of file.

    scripts/source-check.py --dir /tmp/sources --emby /path/EmbyServer --xtream /path/tuliprox

It makes one film (Dune: Part Two) in every format of playback-format-fixtures.py and one episode (Breaking Bad S1 E1), and
serves them from WebDAV (the Apache that comes with macOS), a Stremio add-on, an M3U playlist and, where their programs are
given, Emby and an Xtream server (tuliprox). When everything answers it writes sources.json, for the app to play from:

    FLOW_TEST_SOURCES=/tmp/sources/sources.json FLOW_CHECK_ONLY=streams FLOW_CHECK_FILM=693134,show1396 scripts/player-check.sh ios

Every server listens on this Mac alone and has a password made for the run. Stop it with Ctrl-C.
"""

import argparse
import functools
import http.server
import importlib.util
import json
import os
import secrets
import shutil
import signal
import subprocess
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("fixtures", HERE / "playback-format-fixtures.py")
fixtures = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixtures)

FILES, DAV, EMBY, XTREAM = 18090, 18080, 18098, 18091
FILM = "Dune Part Two (2024)"
SHOW = "Breaking Bad (2008)"
FILM_IMDB, EPISODE_IMDB = "tt15239678", "tt0903747:1:1"


def make_media(root):
    """Every video fixture as a version of the one film, and two of them as the one episode."""
    raw, media = root / "raw", root / "media"
    if not (raw / "done").exists():
        raw.mkdir(parents=True, exist_ok=True)
        # Anything under three minutes counts as the short clip an add-on sends in place of a film, and is refused.
        fixtures.generate(raw, [shutil.which("ffmpeg"), "-hide_banner", "-loglevel", "error", "-nostdin", "-y"], seconds=190)
        (raw / "done").touch()
    film, season = media / "Movies" / FILM, media / "Shows" / SHOW / "Season 01"
    film.mkdir(parents=True, exist_ok=True)
    season.mkdir(parents=True, exist_ok=True)
    films = []
    for path, _, _ in fixtures.FIXTURES:
        if "/" in path or path.startswith("audio."):
            continue
        name = f"{FILM} - {Path(path).stem}{Path(path).suffix}"
        if not (film / name).exists():
            (film / name).hardlink_to(raw / path)
        films.append(name)
    episodes = []
    for path in ("h264-aac.mkv", "xvid.avi"):
        name = f"Breaking Bad S01E01 - {path}"
        if not (season / name).exists():
            (season / name).hardlink_to(raw / path)
        episodes.append(name)
    # One each: Emby keeps this many versions as films of their own.
    for name in films:
        (film / name).with_suffix(".nfo").write_text(
            f"<movie><title>Dune: Part Two</title><year>2024</year><tmdbid>693134</tmdbid><imdbid>{FILM_IMDB}</imdbid></movie>")
    (media / "Shows" / SHOW / "tvshow.nfo").write_text(
        "<tvshow><title>Breaking Bad</title><year>2008</year><tmdbid>1396</tmdbid><imdb_id>tt0903747</imdb_id></tvshow>")
    return media, films, episodes


def address(*parts):
    return f"http://127.0.0.1:{FILES}/" + "/".join(urllib.parse.quote(part) for part in parts)


def write_lists(root, media, films, episodes):
    """The add-on's answers and the playlist, as files the file server hands out."""
    film = [(name, address("Movies", FILM, name)) for name in films]
    episode = [(name, address("Shows", SHOW, "Season 01", name)) for name in episodes]
    addon = media / "addon"
    for kind, key, found in (("movie", FILM_IMDB, film), ("series", EPISODE_IMDB, episode)):
        folder = addon / "stream" / kind
        folder.mkdir(parents=True, exist_ok=True)
        streams = [dict(name="Test 1080p", title=name, url=url, behaviorHints=dict(filename=name)) for name, url in found]
        (folder / f"{key}.json").write_text(json.dumps(dict(streams=streams)))
    (addon / "manifest.json").write_text(json.dumps(dict(
        id="test.marquee.sources", version="1.0.0", name="Test Add-on", description="Every kind of file",
        resources=["stream"], types=["movie", "series"], idPrefixes=["tt"], catalogs=[])))
    lines = ["#EXTM3U", '#EXTINF:-1 group-title="Channels",Test Channel', address("live", "index.m3u8")]
    for name, url in film:
        lines += [f'#EXTINF:-1 group-title="Movies",Dune: Part Two (2024) {name.split(" - ")[1]}', url]
    for name, url in episode[:1]:
        lines += ['#EXTINF:-1 group-title="Series",Breaking Bad S01 E01', url]
    (media / "list.m3u").write_text("\n".join(lines) + "\n")
    return address("addon", "manifest.json"), address("list.m3u")


class Handler(fixtures.Handler):
    def log_message(self, *_):
        pass


def serve_files(media):
    server = http.server.ThreadingHTTPServer(("127.0.0.1", FILES), functools.partial(Handler, directory=str(media)))
    threading.Thread(target=server.serve_forever, daemon=True).start()


def start_live(media):
    (media / "live").mkdir(exist_ok=True)
    source = media / "Movies" / FILM / f"{FILM} - h264-aac.mkv"
    return subprocess.Popen(
        [shutil.which("ffmpeg"), "-hide_banner", "-loglevel", "error", "-nostdin", "-re", "-stream_loop", "-1", "-i", str(source),
         "-c", "copy", "-hls_time", "2", "-hls_list_size", "8", "-hls_flags", "delete_segments", "index.m3u8"], cwd=media / "live")


def start_dav(root, media, password):
    home = root / "dav"
    home.mkdir(exist_ok=True)
    subprocess.run(["htpasswd", "-ic", str(home / "users"), "tester"], input=password.encode(), check=True, capture_output=True)
    modules = "mpm_prefork unixd authn_core authn_file authz_core authz_user auth_basic mime dav dav_fs".split()
    conf = [f"LoadModule {name}_module libexec/apache2/mod_{name}.so" for name in modules]
    (home / "httpd.conf").write_text("\n".join([
        'ServerRoot "/usr"', f"Listen 127.0.0.1:{DAV}", "ServerName localhost", f'PidFile "{home}/pid"', f'ErrorLog "{home}/error.log"',
        f'Mutex "file:{home}"', *conf, "TypesConfig /private/etc/apache2/mime.types", f'DavLockDB "{home}/lock"', f'DocumentRoot "{media}"',
        f'<Directory "{media}">', "Dav On", "AuthType Basic", 'AuthName "test"', f'AuthUserFile "{home}/users"', "Require valid-user", "</Directory>", ""]))
    return subprocess.Popen(["/usr/sbin/httpd", "-DFOREGROUND", "-f", str(home / "httpd.conf")])


def ask(url, body=None, headers=None, method=None):
    data = None if body is None else json.dumps(body).encode()
    request = urllib.request.Request(url, data=data, headers={"Content-Type": "application/json", **(headers or {})}, method=method)
    with urllib.request.urlopen(request, timeout=30) as response:
        raw = response.read()
    return json.loads(raw) if raw.strip()[:1] in (b"{", b"[") else raw


def wait_for(what, question, seconds=120):
    until = time.time() + seconds
    while time.time() < until:
        try:
            answer = question()
            if answer:
                return answer
        except (OSError, ValueError, KeyError):
            pass
        time.sleep(1)
    raise SystemExit(f"{what} didn't answer.")


def start_emby(root, media, password, program):
    home = root / "emby"
    (home / "config").mkdir(parents=True, exist_ok=True)
    # Emby listens on the whole network whatever its settings say, so it is made to ask for this Mac's own address.
    library = root / "loopback-only.dylib"
    subprocess.run(["clang", "-dynamiclib", "-o", str(library), str(HERE / "loopback-only.c")], check=True)
    (home / "config" / "system.xml").write_text(
        f"<?xml version=\"1.0\"?><ServerConfiguration><EnableUPnP>false</EnableUPnP><PublicPort>{EMBY}</PublicPort>"
        f"<HttpServerPortNumber>{EMBY}</HttpServerPortNumber><EnableHttps>false</EnableHttps><EnableRemoteAccess>false</EnableRemoteAccess>"
        "<EnableAutomaticRestart>false</EnableAutomaticRestart><EnableAutoUpdate>false</EnableAutoUpdate></ServerConfiguration>")
    ffmpeg = shutil.which("ffmpeg")
    process = subprocess.Popen(
        [program, "-programdata", str(home), "-ffmpeg", ffmpeg,
         "-ffprobe", str(Path(ffmpeg).with_name("ffprobe")), "-noautorunwebapp"], stdout=(home / "out.log").open("w"), stderr=subprocess.STDOUT,
        env={**os.environ, "DYLD_INSERT_LIBRARIES": str(library)})
    base = f"http://127.0.0.1:{EMBY}/emby"
    wait_for("Emby", lambda: "Version" in ask(f"{base}/System/Info/Public"))
    who = {"X-Emby-Authorization": 'MediaBrowser Client="Setup", Device="Mac", DeviceId="setup", Version="1.0"'}

    def login(word):
        return ask(f"{base}/Users/AuthenticateByName", dict(Username="tester", Pw=word), who)

    try:
        ask(f"{base}/Startup/Configuration", dict(UICulture="en-US", MetadataCountryCode="US", PreferredMetadataLanguage="en"))
        ask(f"{base}/Startup/User", dict(Name="tester", Password=password))
        ask(f"{base}/Startup/RemoteAccess", dict(EnableRemoteAccess=False, EnableAutomaticPortMapping=False))
        ask(f"{base}/Startup/Complete", {})
    except urllib.error.HTTPError as error:
        print(f"Emby's setup said {error.code}: it was set up before", flush=True)
    try:
        user = login(password)
    except urllib.error.HTTPError:
        user = login("")  # Emby's setup leaves the password for later.
        ask(f"{base}/Users/{user['User']['Id']}/Password", dict(CurrentPw="", NewPw=password), {"X-Emby-Token": user["AccessToken"]})
        user = login(password)
    key = {"X-Emby-Token": user["AccessToken"]}
    if not ask(f"{base}/Library/VirtualFolders", headers=key):
        for name, kind in (("Movies", "movies"), ("Shows", "tvshows")):
            ask(f"{base}/Library/VirtualFolders?refreshLibrary=true", dict(
                Name=name, CollectionType=kind, Paths=[str(media / name)],
                LibraryOptions=dict(ContentType=kind, PathInfos=[dict(Path=str(media / name))])), key)
    found = f"{base}/Users/{user['User']['Id']}/Items?Recursive=true&IncludeItemTypes="
    wait_for("Emby's library", lambda: ask(found + "Movie", headers=key)["TotalRecordCount"] and ask(found + "Episode", headers=key)["TotalRecordCount"], 300)
    return process


def check_private(processes):
    """Every port has to be on the loopback address. Asking a server from this Mac proves nothing: macOS lets it reach itself."""
    for process in processes:
        listing = subprocess.run(["lsof", "-nP", "-a", "-p", str(process.pid), "-i"], capture_output=True, text=True).stdout
        for line in listing.splitlines()[1:]:
            name = line.split()[8].split("->")[0]
            if not name.startswith(("127.0.0.1:", "[::1]:", "localhost:")):
                raise SystemExit(f"{line.split()[0]} listens on {name}, which other machines can reach.")


def start_xtream(root, playlist, password, program):
    home = root / "xtream"
    for folder in ("config", "data", "backup", "web"):
        (home / folder).mkdir(parents=True, exist_ok=True)
    (home / "config" / "config.yml").write_text(
        f"process_parallel: true\napi:\n  host: 127.0.0.1\n  port: {XTREAM}\n  web_root: {home}/web\nworking_dir: {home}/data\n"
        f"backup_dir: {home}/backup\nupdate_on_boot: true\nuser_access_control: true\n")
    (home / "config" / "source.yml").write_text(
        f"inputs:\n  - name: test\n    type: m3u\n    url: {playlist}\nsources:\n  - inputs: [test]\n    targets:\n      - name: test\n"
        "        output:\n          - type: xtream\n")
    login = home / "config" / "api-proxy.yml"
    login.write_text(
        f"server:\n- name: default\n  protocol: http\n  host: 127.0.0.1\n  port: \"{XTREAM}\"\n  timezone: UTC\n  message: test\n"
        f"user:\n- target: test\n  credentials:\n  - username: tester\n    password: \"{password}\"\n    proxy: redirect\n"
        "    server: default\n    max_connections: 4\n    status: Active\n")
    login.chmod(0o600)
    process = subprocess.Popen([program, "-H", str(home), "-p", str(home / "config"), "-s"],
                               stdout=(home / "out.log").open("w"), stderr=subprocess.STDOUT)
    api = f"http://127.0.0.1:{XTREAM}/player_api.php?username=tester&password={password}"
    wait_for("The Xtream server", lambda: ask(f"{api}&action=get_vod_streams"))
    return process


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--dir", required=True, type=Path, help="a temporary folder for the files and the servers' own data")
    parser.add_argument("--emby", help="the EmbyServer program inside the official download")
    parser.add_argument("--xtream", help="the tuliprox program")
    args = parser.parse_args()
    root = args.dir.resolve()
    root.mkdir(parents=True, exist_ok=True)
    root.chmod(0o700)
    secret = root / "password"
    if not secret.exists():
        secret.touch(0o600)
        secret.write_text(secrets.token_hex(8))
    password = secret.read_text()

    def stop(*_):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, stop)
    processes = []
    try:
        media, films, episodes = make_media(root)
        serve_files(media)
        addon, playlist = write_lists(root, media, films, episodes)
        processes.append(start_live(media))
        processes.append(start_dav(root, media, password))
        login = dict(username="tester", password=password)
        sources = dict(webDAV=[dict(url=f"http://127.0.0.1:{DAV}/", **login)], addons=[addon], iptv=[dict(kind="m3u", url=playlist)], servers=[])
        if args.emby:
            processes.append(start_emby(root, media, password, args.emby))
            sources["servers"].append(dict(kind="emby", url=f"http://127.0.0.1:{EMBY}", **login))
        if args.xtream:
            processes.append(start_xtream(root, playlist, password, args.xtream))
            sources["iptv"].append(dict(kind="xtream", url=f"http://127.0.0.1:{XTREAM}", **login))
        check_private(processes)
        out = root / "sources.json"
        out.touch(0o600)
        out.write_text(json.dumps(sources, indent=2))
        print(f"Serving {len(films)} kinds of file. {out}", flush=True)
        while all(process.poll() is None for process in processes):
            time.sleep(1)
        print("A server stopped by itself.", flush=True)
    except KeyboardInterrupt:
        pass
    finally:
        for process in processes:
            process.terminate()
        for process in processes:
            try:
                process.wait(10)
            except subprocess.TimeoutExpired:
                process.kill()


if __name__ == "__main__":
    main()
