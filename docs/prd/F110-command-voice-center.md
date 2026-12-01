# PRD: F110 — Command & Voice Center

## Overview
Command palette for sending actions to projects remotely, with voice feedback (TTS) on action results. Actions are queued as JSON and consumed by Agent Papa via polling.

## Deliverables
1. Command palette with 4 preset actions + custom command input
2. Actions queue API (POST to queue, GET to poll, PATCH to mark executed)
3. Web Speech API (SpeechSynthesis) voice feedback on command results
4. Touch-optimized buttons for mobile use
