import sys
import time
import requests
from concurrent.futures import ThreadPoolExecutor

BASE = "http://localhost:5000"
N = 20
if len(sys.argv) > 1:
    N = int(sys.argv[1])


def login(i):
    body = {"email": f"load{i}@test.com", "password": "Passw0rd!"}
    r = requests.post(f"{BASE}/auth/login", json=body)
    token = r.json()["data"]["access_token"]
    return {"Authorization": "Bearer " + token}


def search(headers):
    start = time.time()
    r = requests.post(f"{BASE}/search/", json={"search_input": "radiohead creep"}, headers=headers)
    job_id = r.json()["data"]["job_id"]
    while True:
        r = requests.get(f"{BASE}/search/status/{job_id}", headers=headers)
        if r.json()["data"]["status"] in ("SUCCESS", "FAILURE"):
            break
        time.sleep(0.2)
    return time.time() - start


users = []
for i in range(N):
    users.append(login(i))

with ThreadPoolExecutor(N) as pool:
    times = list(pool.map(search, users))

times.sort()
print("median:", round(times[N // 2], 2), "slowest:", round(times[-1], 2))
