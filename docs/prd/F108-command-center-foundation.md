# PRD: F108 — Command Center Foundation (Remote)

## Overview
Create a separate repository `didio-command-center` — a Next.js web application hosted on Render, serving as the remote Command Center for all projects orchestrated by claude-didio-config. Single-user authentication via Google OAuth (eduardorutkoskididio@gmail.com). JSON file persistence for project snapshots. Mobile-first PWA.

## Problem
The current dashboard (`didio dashboard`) runs locally on port 8844 and is only accessible from the development machine. There is no way to monitor or control projects remotely (e.g., from a phone).

## Solution
A cloud-hosted Command Center that:
1. Receives project snapshots via REST API (from Agent Papa in F111)
2. Persists state as JSON files on Render's persistent disk
3. Authenticates via Google OAuth (single whitelisted email)
4. Serves a mobile-first PWA dashboard

## Deliverables

### Wave 0 — Foundation (parallel)
1. **T01**: Next.js 14 App Router project scaffold with Tailwind + shadcn/ui
2. **T02**: NextAuth.js Google OAuth — whitelist `eduardorutkoskididio@gmail.com` only
3. **T03**: JSON persistence layer — `data/<project-slug>/snapshot.json` with timestamped history
4. **T04**: Render deploy config (`render.yaml`, env vars, persistent disk mount)

### Wave 1 — API Core (parallel)
5. **T05**: `POST /api/projects/:slug/sync` — receive and persist project snapshot
6. **T06**: `GET /api/projects` — list all projects with health summary
7. **T07**: `GET /api/projects/:slug/state` — full project state
8. **T08**: API middleware: auth guard on all `/api/*` routes (session or API key)

### Wave 2 — Infrastructure
9. **T09**: PWA manifest + service worker for offline support
10. **T10**: Health check endpoint `GET /api/health` for Render monitoring
11. **T11**: 12 TAP E2E tests
12. **T12**: README + architecture diagram

## Tech Stack
- **Framework**: Next.js 14 (App Router)
- **UI**: Tailwind CSS + shadcn/ui
- **Auth**: NextAuth.js + Google OAuth Provider
- **Persistence**: JSON files on Render persistent disk (`/data/`)
- **Deploy**: Render Web Service
- **PWA**: next-pwa or manual manifest + SW

## Security
- Google OAuth single-user whitelist
- API key for machine-to-machine sync (env var `COMMAND_CENTER_API_KEY`)
- HTTPS enforced by Render
- No secrets in repo — all via env vars

## API Contract

### POST /api/projects/:slug/sync
```json
{
  "project_name": "claude-didio-config",
  "timestamp": "2026-12-01T12:00:00Z",
  "version": "0.9.0",
  "health": { "score": 85, "grade": "B", "status": "ok", "subsystems": [...] },
  "pipelines": { "pipelines": [...], "counts": {...} },
  "warroom": { "cards": [...], "counts": {...} },
  "squad": { "agents": [...] },
  "alerts": { "alerts": [...], "pending_count": 0 },
  "cost": { "scanners": {...} },
  "approvals": { "chains": [...] },
  "scheduler": { "queue": [...] }
}
```

### GET /api/projects
```json
{
  "projects": [
    {
      "slug": "claude-didio-config",
      "name": "claude-didio-config",
      "last_sync": "2026-12-01T12:00:00Z",
      "health_score": 85,
      "health_grade": "B",
      "pipelines_running": 2,
      "alerts_pending": 1
    }
  ]
}
```
