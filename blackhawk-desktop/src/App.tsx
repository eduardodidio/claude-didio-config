import { useState, useEffect } from "react";
import { CheckCircle, ExternalLink, AlertTriangle } from "lucide-react";
import { useAlerts } from "@/hooks/useAlerts";
import { useBoardState } from "@/hooks/useBoardState";
import { executeAction, openInBrowser, getCommandCenterStatus } from "@/lib/tauriBridge";
import { useWhitelabel } from "@/hooks/useWhitelabel";

function App() {
  const { activeAlerts } = useAlerts();
  const { board } = useBoardState();
  const [ccActive, setCcActive] = useState(false);
  const { get: wl } = useWhitelabel();

  useEffect(() => {
    getCommandCenterStatus().then(s => setCcActive(s.active)).catch(() => {});
  }, []);

  const pendingCards = board.cards.filter(
    (c) => c.column === "REVIEW" || c.column === "PLANNING"
  );

  const runningCards = board.cards.filter(
    (c) => c.column === "RUNNING"
  );

  const handleOpenInBrowser = async (path: string) => {
    try {
      await openInBrowser(`http://localhost:7777${path}`);
    } catch {
      window.open(`http://localhost:7777${path}`, "_blank");
    }
  };

  const handleApprove = async (feature: string) => {
    try {
      await executeAction(
        `bash -c "cd $(cat /tmp/.didio-project-root 2>/dev/null || echo .) && didio approve ${feature} 2>&1"`
      );
    } catch (e) {
      console.error("Approve failed:", e);
    }
  };

  return (
    <div className="h-screen bg-[#0d1117] text-[#c9d1d9] flex flex-col overflow-hidden select-none">
      {/* Status Bar */}
      <div className="flex items-center gap-2 px-3 py-2 border-b border-[#30363d] bg-[#161b22]">
        <div
          className={`w-2.5 h-2.5 rounded-full ${
            activeAlerts.length > 0
              ? "bg-[#f85149] animate-pulse"
              : "bg-[#3fb950]"
          }`}
        />
        <span className="text-xs font-medium flex-1">
          {activeAlerts.length > 0
            ? `${activeAlerts.length} alert${activeAlerts.length > 1 ? "s" : ""}`
            : wl("ui.status_ok")}
        </span>
        {runningCards.length > 0 && (
          <span className="text-[10px] text-[#8b949e] bg-[#0d1117] px-1.5 py-0.5 rounded">
            {runningCards.length} running
          </span>
        )}
        {ccActive && (
          <span className="text-[9px] text-[#d29922] bg-[#0d1117] px-1.5 py-0.5 rounded border border-[#d29922]">
            Personal
          </span>
        )}
      </div>

      {/* Pending Approvals */}
      <div className="flex-1 overflow-y-auto">
        {pendingCards.length > 0 ? (
          <div className="p-2">
            <div className="text-[10px] uppercase tracking-wider text-[#8b949e] px-1 pb-1">
              Pending
            </div>
            {pendingCards.map((card) => (
              <div
                key={card.feature}
                className="flex items-center gap-2 px-2 py-1.5 rounded hover:bg-[#161b22] group"
              >
                <span className="text-xs font-mono flex-1 truncate">
                  {card.feature}
                </span>
                <span className="text-[10px] text-[#8b949e]">
                  {card.column}
                </span>
                <button
                  onClick={() => handleApprove(card.feature)}
                  className="opacity-0 group-hover:opacity-100 p-0.5 rounded hover:bg-[#238636] transition-all"
                  title={wl("ui.approve_action")}
                >
                  <CheckCircle className="w-3.5 h-3.5 text-[#3fb950]" />
                </button>
              </div>
            ))}
          </div>
        ) : (
          <div className="flex items-center justify-center h-full text-[#484f58] text-xs">
            No pending items
          </div>
        )}

        {/* Active Alerts */}
        {activeAlerts.length > 0 && (
          <div className="p-2 border-t border-[#30363d]">
            <div className="text-[10px] uppercase tracking-wider text-[#8b949e] px-1 pb-1">
              Alerts
            </div>
            {activeAlerts.slice(0, 3).map((alert) => (
              <div
                key={alert.id}
                className="flex items-center gap-2 px-2 py-1 text-xs"
              >
                <AlertTriangle className="w-3 h-3 text-[#d29922] shrink-0" />
                <span className="truncate text-[#c9d1d9]">{alert.message}</span>
              </div>
            ))}
          </div>
        )}
      </div>

      {/* Dashboard Links */}
      <div className="border-t border-[#30363d] bg-[#161b22] p-2 grid grid-cols-3 gap-1">
        {[
          { label: wl("concepts.hq"), path: "/" },
          { label: wl("boards.tactical"), path: "/#board" },
          { label: wl("concepts.ops"), path: "/#pipeline" },
        ].map((link) => (
          <button
            key={link.path}
            onClick={() => handleOpenInBrowser(link.path)}
            className="flex items-center justify-center gap-1 px-2 py-1.5 text-[10px] rounded bg-[#0d1117] hover:bg-[#30363d] text-[#58a6ff] transition-colors"
          >
            <ExternalLink className="w-3 h-3" />
            {link.label}
          </button>
        ))}
      </div>
    </div>
  );
}

export default App;
