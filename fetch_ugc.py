#!/usr/bin/env python3
"""
Find small-but-engaged UGC creators on Instagram using Apify.

Pipeline
  1. Discover: scrape recent posts from UGC hashtags (apify/instagram-hashtag-scraper)
     and collect the unique post authors as candidates.
  2. Enrich:   look up every candidate's profile (apify/instagram-profile-scraper).
  3. Filter:   2,000-20,000 followers, not verified, posted recently,
               engagement rate above a threshold.
  4. Score:    rank by engagement + reel views + "young creator" bio signals.
  5. Export:   output/ugc_influencers.csv

Stdlib only. Intermediate results are cached in output/ so an interrupted run
resumes without paying for the same data twice.

Auth: reads APIFY_TOKEN from the environment. If the token is stored as a
network secret instead (injected by a proxy), leave APIFY_TOKEN unset.
"""

import argparse
import csv
import json
import os
import re
import statistics
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone

API = "https://api.apify.com/v2"
HASHTAG_ACTOR = "apify~instagram-hashtag-scraper"
PROFILE_ACTOR = "apify~instagram-profile-scraper"

DEFAULT_HASHTAGS = [
    "ugccreator", "ugc", "ugccommunity", "ugcportfolio", "ugccontent",
    "ugccreators", "ugcexample", "contentcreator", "ugcvideo", "ugcbeauty",
    "ugcfashion", "ugcskincare", "ugcfood", "ugctech", "ugcfitness",
    "newugccreator", "ugcgirl", "ugcmom", "ugcindia", "ugcus",
]

YOUNG_PATTERNS = [
    r"\b(1[89]|2[0-6])\s*(y/?o|yrs?|years?)\b",  # "21 y/o", "23 yrs"
    r"\bgen\s?z\b", r"\bstudent\b", r"\buni(versity)?\b", r"\bcollege\b",
    r"\bclass of 20(2[0-9])\b", r"\b'0[0-9]\b", r"\b200[0-7]\b",
    r"\bnew ugc\b", r"\baspiring\b",
]
UGC_PATTERNS = [r"\bugc\b", r"content creator", r"\bcreator\b", r"\bportfolio\b",
                r"\bcollab", r"\bbrand deals?\b", r"\bpr\b", r"\bdm for\b"]
EMAIL_RE = re.compile(r"[\w.+-]+@[\w-]+\.[\w.-]+")


# ---------------------------------------------------------------- Apify client
def _request(method, path, body=None, params=None):
    params = dict(params or {})
    token = os.environ.get("APIFY_TOKEN")
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    url = f"{API}{path}"
    if params:
        url += "?" + urllib.parse.urlencode(params)
    data = json.dumps(body).encode() if body is not None else None
    for attempt in range(5):
        try:
            req = urllib.request.Request(url, data=data, headers=headers, method=method)
            with urllib.request.urlopen(req, timeout=120) as r:
                return json.loads(r.read().decode() or "null")
        except urllib.error.HTTPError as e:
            msg = e.read().decode(errors="replace")[:500]
            if e.code in (429, 500, 502, 503, 504) and attempt < 4:
                time.sleep(2 ** attempt * 3)
                continue
            sys.exit(f"Apify API error {e.code} on {path}: {msg}")
        except urllib.error.URLError as e:
            if attempt < 4:
                time.sleep(2 ** attempt * 3)
                continue
            sys.exit(f"Network error reaching Apify: {e}")


def run_actor(actor, actor_input, label):
    run = _request("POST", f"/acts/{actor}/runs", body=actor_input)["data"]
    run_id = run["id"]
    print(f"  [{label}] started run {run_id}", flush=True)
    while run["status"] in ("READY", "RUNNING"):
        time.sleep(15)
        run = _request("GET", f"/actor-runs/{run_id}")["data"]
        usage = run.get("usageTotalUsd")
        print(f"  [{label}] {run['status']}" + (f" (${usage:.2f})" if usage else ""), flush=True)
    if run["status"] != "SUCCEEDED":
        print(f"  [{label}] run ended {run['status']}; keeping partial results", flush=True)
    items, offset = [], 0
    while True:
        page = _request("GET", f"/datasets/{run['defaultDatasetId']}/items",
                        params={"offset": offset, "limit": 1000, "clean": "true"})
        if not page:
            break
        items.extend(page)
        offset += len(page)
    return items


# ---------------------------------------------------------------- pipeline
def load(path):
    if os.path.exists(path):
        with open(path) as f:
            return json.load(f)
    return None


def save(path, obj):
    with open(path, "w") as f:
        json.dump(obj, f)


def discover(hashtags, posts_per_tag, out):
    cache = os.path.join(out, "candidates.json")
    cached = load(cache)
    if cached:
        print(f"Step 1: using cached {len(cached)} candidates")
        return cached
    print(f"Step 1: scraping {posts_per_tag} posts from each of {len(hashtags)} hashtags")
    posts = run_actor(HASHTAG_ACTOR, {"hashtags": hashtags, "resultsLimit": posts_per_tag,
                                      "resultsType": "posts"}, "hashtags")
    users = sorted({p.get("ownerUsername") for p in posts if p.get("ownerUsername")})
    save(cache, users)
    print(f"  -> {len(posts)} posts, {len(users)} unique creators")
    return users


def enrich(usernames, out, batch=500):
    cache = os.path.join(out, "profiles.json")
    profiles = load(cache) or {}
    todo = [u for u in usernames if u not in profiles]
    print(f"Step 2: profiles cached={len(profiles)}, to fetch={len(todo)}")
    for i in range(0, len(todo), batch):
        chunk = todo[i:i + batch]
        for p in run_actor(PROFILE_ACTOR, {"usernames": chunk}, f"profiles {i + len(chunk)}/{len(todo)}"):
            if p.get("username"):
                profiles[p["username"]] = p
        for u in chunk:
            profiles.setdefault(u, None)  # mark as tried (private/missing)
        save(cache, profiles)
    return profiles


def score(p, min_f, max_f, min_er, max_age_days):
    if not p or p.get("private") or p.get("verified"):
        return None
    followers = p.get("followersCount") or 0
    if not (min_f <= followers <= max_f):
        return None
    posts = p.get("latestPosts") or []
    if len(posts) < 3:
        return None
    now = datetime.now(timezone.utc)
    dates = []
    for x in posts:
        try:
            dates.append(datetime.fromisoformat(x["timestamp"].replace("Z", "+00:00")))
        except (KeyError, ValueError, AttributeError):
            pass
    if not dates or (now - max(dates)).days > max_age_days:
        return None
    eng = [(x.get("likesCount") or 0) + (x.get("commentsCount") or 0) for x in posts]
    er = statistics.median(eng) / followers * 100
    if er < min_er:
        return None
    views = [x.get("videoViewCount") or x.get("videoPlayCount") or 0 for x in posts
             if x.get("type") == "Video" or x.get("videoViewCount")]
    avg_views = int(statistics.mean(views)) if views else 0
    bio = (p.get("biography") or "").lower()
    young = sum(bool(re.search(rx, bio)) for rx in YOUNG_PATTERNS)
    ugc = sum(bool(re.search(rx, bio)) for rx in UGC_PATTERNS)
    reach_ratio = avg_views / followers if followers else 0
    total = min(er, 15) * 4 + min(reach_ratio, 5) * 8 + young * 6 + ugc * 4
    email = p.get("businessEmail") or (EMAIL_RE.search(p.get("biography") or "") or [None])[0]
    return {
        "username": p["username"],
        "profile_url": f"https://www.instagram.com/{p['username']}/",
        "full_name": p.get("fullName") or "",
        "followers": followers,
        "engagement_rate_pct": round(er, 2),
        "avg_reel_views": avg_views,
        "views_to_followers": round(reach_ratio, 2),
        "young_signals": young,
        "ugc_signals": ugc,
        "score": round(total, 1),
        "category": p.get("businessCategoryName") or "",
        "email": email or "",
        "external_url": p.get("externalUrl") or "",
        "last_post": max(dates).date().isoformat(),
        "bio": (p.get("biography") or "").replace("\n", " "),
    }


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--target", type=int, default=1000, help="creators wanted in the final list")
    ap.add_argument("--hashtags", default=",".join(DEFAULT_HASHTAGS))
    ap.add_argument("--posts-per-tag", type=int, default=300)
    ap.add_argument("--max-profiles", type=int, default=5000,
                    help="cap on profiles looked up (cost control: ~$2.3-2.6 per 1,000)")
    ap.add_argument("--min-followers", type=int, default=2000)
    ap.add_argument("--max-followers", type=int, default=20000)
    ap.add_argument("--min-er", type=float, default=2.0, help="min median engagement rate, %%")
    ap.add_argument("--max-age-days", type=int, default=30, help="must have posted within N days")
    ap.add_argument("--young-only", action="store_true", help="keep only bios with a young signal")
    ap.add_argument("--out", default="output")
    a = ap.parse_args()

    os.makedirs(a.out, exist_ok=True)
    tags = [t.strip().lstrip("#") for t in a.hashtags.split(",") if t.strip()]
    est = len(tags) * a.posts_per_tag * 0.0027 + a.max_profiles * 0.0026
    print(f"Estimated max Apify spend: ~${est:.2f} (free plan includes $5/month)\n")

    users = discover(tags, a.posts_per_tag, a.out)[: a.max_profiles]
    profiles = enrich(users, a.out)

    print("Step 3: filtering and scoring")
    rows = [r for r in (score(profiles.get(u), a.min_followers, a.max_followers,
                              a.min_er, a.max_age_days) for u in users) if r]
    if a.young_only:
        rows = [r for r in rows if r["young_signals"]]
    rows.sort(key=lambda r: r["score"], reverse=True)
    rows = rows[: a.target]

    path = os.path.join(a.out, "ugc_influencers.csv")
    if rows:
        with open(path, "w", newline="", encoding="utf-8") as f:
            w = csv.DictWriter(f, fieldnames=list(rows[0]))
            w.writeheader()
            w.writerows(rows)
    print(f"\nDone: {len(rows)} creators (target {a.target}) -> {path}")
    if len(rows) < a.target:
        print("Below target: add hashtags, raise --posts-per-tag / --max-profiles, or rerun "
              "(cached data is reused, only new candidates are paid for).")


if __name__ == "__main__":
    main()
