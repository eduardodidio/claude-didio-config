import { useState, useEffect } from "react";
import { getWhitelabelLabels } from "@/lib/tauriBridge";

const DEFAULT_LABELS: Record<string, any> = {
  system: { name: "Black Hawk", assistant: "Black Hawk Alpha", short: "BH" },
  boards: { tactical: "War Room", strategic: "Standard Board" },
  concepts: { squad: "Squad", ops: "Operations", hq: "HQ" },
  ui: { approve_action: "Approve", status_ok: "All clear", status_warn: "Warning", status_error: "Alert" },
};

export function useWhitelabel() {
  const [labels, setLabels] = useState<Record<string, any>>(DEFAULT_LABELS);

  useEffect(() => {
    getWhitelabelLabels().then(setLabels).catch(() => {});
  }, []);

  const get = (path: string): string => {
    const keys = path.split(".");
    let v: any = labels;
    for (const k of keys) {
      v = v?.[k];
      if (v === undefined || v === null) return path;
    }
    return typeof v === "string" ? v : path;
  };

  return { labels, get };
}
