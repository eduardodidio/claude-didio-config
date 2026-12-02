# F115 — System Tray Mini-Panel

**Status:** planned
**Phase:** 12 (Desktop Refinement)

## Problem

O desktop app atual abre uma janela 400x600 (tipo chat completo).
O operador quer algo discreto: um icone no system tray (icones ocultos
do Windows) que, ao clicar, abre um **mini-panel popup** compacto para
aceites rapidos e consultas.

## Requirements

1. **System tray icon** (ja existe no main.rs, manter)
2. **Sem janela principal** — app inicia hidden, so mostra o tray icon
3. **Click no tray** abre mini-panel popup (280x400) ancorado ao tray
4. **Mini-panel** tem 3 areas:
   - **Status bar** (topo): icone + status (Green/Red) + contagem de alertas
   - **Quick actions** (meio): botoes de approve/reject para itens pendentes
   - **Links** (base): abrir Dashboard, Board, Pipeline no browser
5. **Click fora** fecha o popup (auto-hide)
6. **Right-click no tray** mostra menu (Quit, Silent Mode, Open Dashboard)
7. **Linkado com dashboard**: botoes abrem `http://localhost:7777/<view>` no browser default

## Approach

### Wave 0 — Tauri config + window behavior
- T01: Mudar tauri.conf.json: janela inicia hidden, menor (280x400), sem decorations
- T02: Atualizar main.rs: left-click abre popup posicionado perto do tray,
  click fora fecha. Remover toggle show/hide da janela grande.

### Wave 1 — Mini-panel UI
- T03: Novo `App.tsx` simplificado: StatusBar + QuickActions + DashboardLinks
- T04: QuickActions component: lista itens pendentes com approve/reject inline
- T05: DashboardLinks component: botoes que abrem browser via `tauri::api::shell::open`

### Wave 2 — Integration
- T06: Wire whitelabel labels no mini-panel (tema military/corporate)
- T07: Testes E2E (TAP) para o mini-panel

## Acceptance Criteria

- [ ] AC1: App inicia sem janela visivel (so tray icon)
- [ ] AC2: Left-click no tray abre mini-panel 280x400 proximo ao tray
- [ ] AC3: Click fora do mini-panel fecha automaticamente
- [ ] AC4: Right-click mostra context menu (Dashboard, Silent, Quit)
- [ ] AC5: Mini-panel mostra status (green/red) + alertas count
- [ ] AC6: Quick actions: approve/reject itens pendentes inline
- [ ] AC7: Links abrem dashboard views no browser default
- [ ] AC8: Labels respeitam whitelabel theme (military/corporate)
