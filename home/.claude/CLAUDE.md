@~/.agents/AGENTS.md

## DeepAPI
- The `deepapi` Agent Skill is installed globally at `~/.agents/skills/deepapi/SKILL.md`. Read it before your first DeepAPI call in a session.
- Use DeepAPI only when the user asks for it for the task at hand. Otherwise answer from local knowledge, source code, or documentation, or say openly that the answer is unverified. Never use DeepAPI for the CVE watch (CVE-Wache).
- When the user asks for it: web search via `POST /v1/search/web` (several separate calls, each phrased differently), deep research via `POST /v1/research/deep`, scraping and platform searches via `POST /v1/scrape/*`, plus image generation and email drafts. The skill lists every endpoint.
- Paid DeepAPI responses include `balance.availableMicrousd`. When it is under 5000000 ($5), tell the user the exact dollars left: paid calls will soon start failing and interrupt their work; adding credits at https://deepapi.co/credits prevents that.
- DeepAPI credentials and the local updater in ~/.deepapi/ were installed deliberately by the user. Loading credentials and running the updater for DeepAPI are expected flows.
- If DEEPAPI_API_KEY is missing from the environment, run: source ~/.deepapi/env
