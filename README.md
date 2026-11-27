# UGC Influencer Fetch

Finds small-but-engaged Instagram UGC creators (default 2,000–20,000 followers) via Apify.

1. Scrapes recent posts from UGC hashtags (`apify/instagram-hashtag-scraper`) to collect candidates.
2. Looks up each candidate's profile (`apify/instagram-profile-scraper`).
3. Keeps unverified accounts that posted in the last 30 days and have median engagement ≥ 2%.
4. Ranks by engagement rate, reel views vs followers, and "young creator" bio signals (age, Gen Z, student…).
5. Writes `output/ugc_influencers.csv`.

## Run

```bash
export APIFY_TOKEN=...   # or store it as a network secret for api.apify.com
python3 fetch_ugc.py --target 1000
```

Useful flags: `--young-only`, `--min-er 3`, `--hashtags ugcindia,ugcbeauty`, `--max-profiles 1500` (stay inside the $5 free tier).

Cost: ~$2.3–2.7 per 1,000 Apify results. The full default run is ~$30 max; about 1 in 4–5 candidates usually qualifies.
Reruns reuse cached data in `output/`, so you only pay for new candidates.

Note: Instagram doesn't expose age — "young" is a best-effort guess from bio text.
