import json, os, re, shutil, subprocess, sys, time

ORDER = ["se", "phone", "pad", "compile"]
REPO = os.environ["GITHUB_REPOSITORY"]
IOS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT, MORE = "/tmp/padlink-check", "/tmp/padlink-help"
WAIT = float(os.environ.get("HELP_WAIT", 20))


def gh(*a):
    return subprocess.run(["gh", *a, "-R", REPO], capture_output=True, text=True).stdout


def latest(what, group):
    runs = json.loads(gh("run", "list", "-w", "check.yml", "-L", "40", "--json", "databaseId,displayTitle,status,conclusion") or "[]")
    return next((r for r in runs if re.fullmatch(rf"check {what} {group}(-\d+)?", r["displayTitle"])), None)


def started(r):
    jobs = json.loads(gh("run", "view", str(r["databaseId"]), "--json", "jobs") or '{"jobs": []}')["jobs"]
    return any(j.get("steps") for j in jobs)


def take(what, group):
    """기다리는 중이면 그 자리를 취소하고 True. 벌써 돌고 있거나 돌았으면 False, 이 묶음에 없는 갈래면 None"""
    mine = None  # 내가 취소를 부탁한 실행. 그사이 막 시작했어도 취소되면 내가 맡는다
    for _ in range(9):
        r = latest(what, group)
        if not r:
            return None
        if r["status"] == "completed":
            if r["conclusion"] == "cancelled":
                return r["databaseId"] == mine  # 아니면 사람이나 다른 Mac이 가져간 것
            if r["conclusion"] == "success" or started(r):
                return False
        elif r["databaseId"] != mine:
            if r["status"] == "in_progress":
                return False
            gh("run", "cancel", str(r["databaseId"]))
            mine = r["databaseId"]
        time.sleep(WAIT)
    return False


def main():
    own, group = sys.argv[1], sys.argv[2].split("-")[0]
    if own not in ORDER:
        return
    built = own != "compile"  # 시뮬레이터용으로 컴파일해 둔 것이 있나
    i = ORDER.index(own)
    for what in ORDER[i + 1:] + ORDER[:i]:
        got = take(what, group)
        if got is None:
            continue
        if not got:
            break
        print(f"===== {what} 대신 함", flush=True)
        if what != "compile" and not built:  # compile이 배포용 프로젝트로 바꿔 놓았다
            subprocess.run(["xcodegen", "generate", "--spec", "check.yml"], cwd=IOS)
        subprocess.run(["bash", "check/run.sh", what], cwd=IOS, env=dict(os.environ, BUILT="1" if built and what != "compile" else ""))
        built = what != "compile"
        shutil.copytree(f"{ROOT}/check-{what}", f"{MORE}/check-{what}", dirs_exist_ok=True)


main()
