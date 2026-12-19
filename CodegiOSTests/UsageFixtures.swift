import Foundation

/// Real answers of the box's codeg (2026-12-16), read-only routes, with the
/// account names and emails replaced: `get_plan_usage` (the Claude account
/// pool, Codex and Grok), `get_provider_usage` (Grok, Google Antigravity,
/// Mistral, Mistral Vibe, Pi), `get_limit_resets` (Codex) and
/// `usage_pool_manage_info`. Mistral Vibe's read is the box's answer of
/// 2026-12-19 (fork.282), its ask time set to the others'.
/// ``macPlanUsage`` is the same pool as the Mac's codeg shows it: every
/// account mirrored from the box, its name ending in " ☁".
enum UsageFixtures {
    /// When the box answered (epoch seconds): the screen's clock in tests.
    static let now: TimeInterval = 1797423795

    static let planUsage = #"""
{
 "snapshots": [
  {
   "agent": "claude_code",
   "windows": [
    {
     "id": "five_hour",
     "kind": "session",
     "label": "5h",
     "used_percent": 26.0,
     "resets_at": 1797441600,
     "window_minutes": 300,
     "observed_at": 1797423803
    },
    {
     "id": "seven_day",
     "kind": "weekly",
     "label": "7d",
     "used_percent": 61.0,
     "resets_at": 1797919200,
     "window_minutes": 10080,
     "observed_at": 1797423803
    },
    {
     "id": "seven_day_overage_included",
     "kind": "other",
     "label": "7d+",
     "used_percent": 73.0,
     "resets_at": 1797919200,
     "window_minutes": 10080,
     "observed_at": 1797423788
    }
   ],
   "plan_label": null,
   "status": "warning",
   "observed_at": 1797423803,
   "source": "live"
  },
  {
   "agent": "codex",
   "windows": [
    {
     "id": "primary",
     "kind": "weekly",
     "label": "7d",
     "used_percent": 31.0,
     "resets_at": 1797897769,
     "window_minutes": 10080,
     "observed_at": 1797420985
    }
   ],
   "plan_label": "Pro Lite",
   "status": null,
   "observed_at": 1797420985,
   "source": "live"
  },
  {
   "agent": "grok",
   "windows": [],
   "plan_label": "X Premium+",
   "status": null,
   "observed_at": 1797420985,
   "source": "asked",
   "balances": [
    {
     "id": "pay_as_you_go",
     "unit": "usd",
     "remaining": 0.0,
     "used": 0.0,
     "limit": 0.0,
     "unlimited": false
    },
    {
     "id": "prepaid",
     "unit": "usd",
     "remaining": 0.0,
     "used": null,
     "limit": null,
     "unlimited": false
    }
   ]
  }
 ],
 "codex_sessions_dir": "/Users/me/.codex/sessions",
 "codex_rollouts_found": true,
 "pool": {
  "kind": "maxpool",
  "agent": "claude_code",
  "version": "1.24.90",
  "accounts": [
   {
    "name": "team-office",
    "enabled": false,
    "status": "active",
    "state": "disabled",
    "blocked_until": null,
    "serving": false,
    "preferred": false,
    "windows": [
     {
      "id": "seven_day",
      "kind": "weekly",
      "label": "7d",
      "used_percent": 56.99999999999999,
      "resets_at": 1797620400,
      "window_minutes": 10080,
      "observed_at": 1797423782
     }
    ],
    "limit_status": "allowed",
    "weekly_state": "normal",
    "cooling_until": null,
    "in_flight": 0,
    "probe_failures": 0,
    "probe_error_status": null,
    "refresh_failed": false,
    "observed_at": 1797423782,
    "priority": null,
    "reserve": {
     "percent": 30.0,
     "mode": "fixed"
    },
    "resets": {
     "available": 0,
     "grants": [],
     "next_grant_id": null,
     "cooldown_until": null,
     "eligible": null,
     "auto_redeem": false,
     "checked_at": null,
     "limits_reached": [],
     "at_wall": false,
     "wall": [],
     "weekly_utilization": 0.57,
     "weekly_renews_at": 1797620400,
     "renews_soon": false,
     "recommended": false,
     "recommended_grant_id": null,
     "advice": "not at its limit"
    },
    "sources": {
     "seven_day": {
      "state": "estimated",
      "used_percent": 57.0,
      "pool_percent": 29.0,
      "elsewhere_percent": 28.0,
      "elsewhere_low": 20.6,
      "elsewhere_high": 35.4,
      "evidence_percent": 20.3,
      "confidence": "low",
      "period_start": 1797015600
     }
    }
   },
   {
    "name": "personal@example.com",
    "enabled": true,
    "status": "throttled",
    "state": "exhausted",
    "blocked_until": 1797494400,
    "serving": false,
    "preferred": false,
    "windows": [
     {
      "id": "seven_day",
      "kind": "weekly",
      "label": "7d",
      "used_percent": 100.0,
      "resets_at": 1797494400,
      "window_minutes": 10080,
      "observed_at": 1797423752
     }
    ],
    "limit_status": "rejected",
    "weekly_state": "exhausted",
    "cooling_until": 1797494399,
    "in_flight": 0,
    "probe_failures": 1,
    "probe_error_status": 429,
    "refresh_failed": false,
    "observed_at": 1797423752,
    "priority": 1.0,
    "reserve": null,
    "resets": {
     "available": 2,
     "grants": [
      {
       "id": "launch-2610-fable-12mo",
       "label": "New model launch: one more Fable reset at 12 months' tenure",
       "kind": "model_weekly",
       "model": "Fable",
       "refills": [
        "seven_day_fable"
       ],
       "count": 1,
       "expires_at": 1804579140,
       "usable_now": true,
       "requires_limit": false,
       "gives_back_weekly": true
      },
      {
       "id": "launch-2610-fable-6mo",
       "label": "New model launch: one more Fable reset at 6 months' tenure",
       "kind": "model_weekly",
       "model": "Fable",
       "refills": [
        "seven_day_fable"
       ],
       "count": 1,
       "expires_at": 1804579140,
       "usable_now": true,
       "requires_limit": false,
       "gives_back_weekly": true
      }
     ],
     "next_grant_id": "launch-2610-fable-12mo",
     "cooldown_until": null,
     "eligible": true,
     "auto_redeem": false,
     "checked_at": 1797423752,
     "limits_reached": [
      "seven_day"
     ],
     "at_wall": true,
     "wall": [
      "general"
     ],
     "weekly_utilization": 1.0,
     "weekly_renews_at": 1797494400,
     "renews_soon": false,
     "recommended": true,
     "recommended_grant_id": "launch-2610-fable-12mo",
     "advice": "at its weekly limit (100%); reset launch-2610-fable-12mo refills it — use it now?"
    },
    "sources": {
     "seven_day": {
      "state": "estimated",
      "used_percent": 100.0,
      "pool_percent": 100.0,
      "elsewhere_percent": 0.0,
      "elsewhere_low": 0.0,
      "elsewhere_high": 1.8,
      "evidence_percent": 0.0,
      "confidence": "high",
      "period_start": 1796889600
     }
    }
   },
   {
    "name": "team-desk",
    "enabled": false,
    "status": "active",
    "state": "disabled",
    "blocked_until": null,
    "serving": false,
    "preferred": false,
    "windows": [
     {
      "id": "seven_day",
      "kind": "weekly",
      "label": "7d",
      "used_percent": 60.0,
      "resets_at": 1797854400,
      "window_minutes": 10080,
      "observed_at": 1797423766
     }
    ],
    "limit_status": null,
    "weekly_state": "normal",
    "cooling_until": null,
    "in_flight": 0,
    "probe_failures": 0,
    "probe_error_status": null,
    "refresh_failed": false,
    "observed_at": 1797423766,
    "priority": null,
    "reserve": {
     "percent": 30.0,
     "mode": "fixed"
    },
    "resets": {
     "available": 0,
     "grants": [],
     "next_grant_id": null,
     "cooldown_until": null,
     "eligible": null,
     "auto_redeem": false,
     "checked_at": null,
     "limits_reached": [],
     "at_wall": false,
     "wall": [],
     "weekly_utilization": 0.6,
     "weekly_renews_at": 1797854400,
     "renews_soon": false,
     "recommended": false,
     "recommended_grant_id": null,
     "advice": "not at its limit"
    },
    "sources": {
     "seven_day": {
      "state": "estimated",
      "used_percent": 60.0,
      "pool_percent": 0.0,
      "elsewhere_percent": 60.0,
      "elsewhere_low": 60.0,
      "elsewhere_high": 60.0,
      "evidence_percent": 59.0,
      "confidence": "high",
      "no_pool_use": true,
      "period_start": 1797249600
     }
    }
   },
   {
    "name": "work@example.com",
    "enabled": true,
    "status": "active",
    "state": "available",
    "blocked_until": null,
    "serving": true,
    "preferred": true,
    "windows": [
     {
      "id": "five_hour",
      "kind": "session",
      "label": "5h",
      "used_percent": 26.0,
      "resets_at": 1797441600,
      "window_minutes": 300,
      "observed_at": 1797423794
     },
     {
      "id": "seven_day",
      "kind": "weekly",
      "label": "7d",
      "used_percent": 61.0,
      "resets_at": 1797919200,
      "window_minutes": 10080,
      "observed_at": 1797423794
     },
     {
      "id": "seven_day_fable",
      "kind": "weekly_model",
      "label": "Fable",
      "used_percent": 74.0,
      "resets_at": 1797919200,
      "window_minutes": 10080,
      "observed_at": 1797423794
     }
    ],
    "limit_status": "allowed",
    "weekly_state": "normal",
    "cooling_until": null,
    "in_flight": 4,
    "probe_failures": 0,
    "probe_error_status": null,
    "refresh_failed": false,
    "observed_at": 1797423794,
    "priority": 0.0,
    "reserve": null,
    "resets": {
     "available": 0,
     "grants": [],
     "next_grant_id": null,
     "cooldown_until": null,
     "eligible": true,
     "auto_redeem": false,
     "checked_at": 1797423722,
     "limits_reached": [],
     "at_wall": false,
     "wall": [],
     "weekly_utilization": 0.61,
     "weekly_renews_at": 1797919200,
     "renews_soon": false,
     "recommended": false,
     "recommended_grant_id": null,
     "advice": "not at its limit"
    },
    "sources": {
     "five_hour": {
      "state": "estimated",
      "used_percent": 26.0,
      "pool_percent": 17.2,
      "elsewhere_percent": 8.8,
      "elsewhere_low": 6.0,
      "elsewhere_high": 11.5,
      "evidence_percent": 0.0,
      "confidence": "high",
      "period_start": 1797423600
     },
     "seven_day": {
      "state": "estimated",
      "used_percent": 61.0,
      "pool_percent": 57.9,
      "elsewhere_percent": 3.1,
      "elsewhere_low": 0.7,
      "elsewhere_high": 6.4,
      "evidence_percent": 0.7,
      "confidence": "high",
      "period_start": 1797314400
     }
    }
   }
  ],
  "current_account": "work@example.com",
  "preferred_account": "work@example.com",
  "routing_mode": "preferred",
  "switch_threshold": 90.0,
  "exhausted": false,
  "resumes_at": null,
  "observed_at": 1797423794,
  "checked_at": 1797423795,
  "stale": false,
  "error": null,
  "error_status": null,
  "resets_supported": true,
  "reset_claim_guard_secs": 43200
 }
}
"""#

    static let macPlanUsage = #"""
{
 "snapshots": [
  {
   "agent": "claude_code",
   "windows": [
    {
     "id": "five_hour",
     "kind": "session",
     "label": "5h",
     "used_percent": 26.0,
     "resets_at": 1797441600,
     "window_minutes": 300,
     "observed_at": 1797423803
    },
    {
     "id": "seven_day",
     "kind": "weekly",
     "label": "7d",
     "used_percent": 61.0,
     "resets_at": 1797919200,
     "window_minutes": 10080,
     "observed_at": 1797423803
    },
    {
     "id": "seven_day_overage_included",
     "kind": "other",
     "label": "7d+",
     "used_percent": 73.0,
     "resets_at": 1797919200,
     "window_minutes": 10080,
     "observed_at": 1797423788
    }
   ],
   "plan_label": null,
   "status": "warning",
   "observed_at": 1797423803,
   "source": "live"
  },
  {
   "agent": "codex",
   "windows": [
    {
     "id": "primary",
     "kind": "weekly",
     "label": "7d",
     "used_percent": 31.0,
     "resets_at": 1797897769,
     "window_minutes": 10080,
     "observed_at": 1797420985
    }
   ],
   "plan_label": "Pro Lite",
   "status": null,
   "observed_at": 1797420985,
   "source": "live"
  },
  {
   "agent": "grok",
   "windows": [],
   "plan_label": "X Premium+",
   "status": null,
   "observed_at": 1797420985,
   "source": "asked",
   "balances": [
    {
     "id": "pay_as_you_go",
     "unit": "usd",
     "remaining": 0.0,
     "used": 0.0,
     "limit": 0.0,
     "unlimited": false
    },
    {
     "id": "prepaid",
     "unit": "usd",
     "remaining": 0.0,
     "used": null,
     "limit": null,
     "unlimited": false
    }
   ]
  }
 ],
 "codex_sessions_dir": "/Users/me/.codex/sessions",
 "codex_rollouts_found": true,
 "pool": {
  "kind": "maxpool",
  "agent": "claude_code",
  "version": "1.24.90",
  "accounts": [
   {
    "name": "team-office ☁",
    "enabled": false,
    "status": "active",
    "state": "disabled",
    "blocked_until": null,
    "serving": false,
    "preferred": false,
    "windows": [
     {
      "id": "seven_day",
      "kind": "weekly",
      "label": "7d",
      "used_percent": 56.99999999999999,
      "resets_at": 1797620400,
      "window_minutes": 10080,
      "observed_at": 1797423782
     }
    ],
    "limit_status": "allowed",
    "weekly_state": "normal",
    "cooling_until": null,
    "in_flight": 0,
    "probe_failures": 0,
    "probe_error_status": null,
    "refresh_failed": false,
    "observed_at": 1797423782,
    "priority": null,
    "reserve": {
     "percent": 30.0,
     "mode": "fixed"
    },
    "resets": {
     "available": 0,
     "grants": [],
     "next_grant_id": null,
     "cooldown_until": null,
     "eligible": null,
     "auto_redeem": false,
     "checked_at": null,
     "limits_reached": [],
     "at_wall": false,
     "wall": [],
     "weekly_utilization": 0.57,
     "weekly_renews_at": 1797620400,
     "renews_soon": false,
     "recommended": false,
     "recommended_grant_id": null,
     "advice": "not at its limit"
    },
    "sources": {
     "seven_day": {
      "state": "estimated",
      "used_percent": 57.0,
      "pool_percent": 29.0,
      "elsewhere_percent": 28.0,
      "elsewhere_low": 20.6,
      "elsewhere_high": 35.4,
      "evidence_percent": 20.3,
      "confidence": "low",
      "period_start": 1797015600
     }
    }
   },
   {
    "name": "personal@example.com ☁",
    "enabled": true,
    "status": "throttled",
    "state": "exhausted",
    "blocked_until": 1797494400,
    "serving": false,
    "preferred": false,
    "windows": [
     {
      "id": "seven_day",
      "kind": "weekly",
      "label": "7d",
      "used_percent": 100.0,
      "resets_at": 1797494400,
      "window_minutes": 10080,
      "observed_at": 1797423752
     }
    ],
    "limit_status": "rejected",
    "weekly_state": "exhausted",
    "cooling_until": 1797494399,
    "in_flight": 0,
    "probe_failures": 1,
    "probe_error_status": 429,
    "refresh_failed": false,
    "observed_at": 1797423752,
    "priority": 1.0,
    "reserve": null,
    "resets": {
     "available": 2,
     "grants": [
      {
       "id": "launch-2610-fable-12mo",
       "label": "New model launch: one more Fable reset at 12 months' tenure",
       "kind": "model_weekly",
       "model": "Fable",
       "refills": [
        "seven_day_fable"
       ],
       "count": 1,
       "expires_at": 1804579140,
       "usable_now": true,
       "requires_limit": false,
       "gives_back_weekly": true
      },
      {
       "id": "launch-2610-fable-6mo",
       "label": "New model launch: one more Fable reset at 6 months' tenure",
       "kind": "model_weekly",
       "model": "Fable",
       "refills": [
        "seven_day_fable"
       ],
       "count": 1,
       "expires_at": 1804579140,
       "usable_now": true,
       "requires_limit": false,
       "gives_back_weekly": true
      }
     ],
     "next_grant_id": "launch-2610-fable-12mo",
     "cooldown_until": null,
     "eligible": true,
     "auto_redeem": false,
     "checked_at": 1797423752,
     "limits_reached": [
      "seven_day"
     ],
     "at_wall": true,
     "wall": [
      "general"
     ],
     "weekly_utilization": 1.0,
     "weekly_renews_at": 1797494400,
     "renews_soon": false,
     "recommended": true,
     "recommended_grant_id": "launch-2610-fable-12mo",
     "advice": "at its weekly limit (100%); reset launch-2610-fable-12mo refills it — use it now?"
    },
    "sources": {
     "seven_day": {
      "state": "estimated",
      "used_percent": 100.0,
      "pool_percent": 100.0,
      "elsewhere_percent": 0.0,
      "elsewhere_low": 0.0,
      "elsewhere_high": 1.8,
      "evidence_percent": 0.0,
      "confidence": "high",
      "period_start": 1796889600
     }
    }
   },
   {
    "name": "team-desk ☁",
    "enabled": false,
    "status": "active",
    "state": "disabled",
    "blocked_until": null,
    "serving": false,
    "preferred": false,
    "windows": [
     {
      "id": "seven_day",
      "kind": "weekly",
      "label": "7d",
      "used_percent": 60.0,
      "resets_at": 1797854400,
      "window_minutes": 10080,
      "observed_at": 1797423766
     }
    ],
    "limit_status": null,
    "weekly_state": "normal",
    "cooling_until": null,
    "in_flight": 0,
    "probe_failures": 0,
    "probe_error_status": null,
    "refresh_failed": false,
    "observed_at": 1797423766,
    "priority": null,
    "reserve": {
     "percent": 30.0,
     "mode": "fixed"
    },
    "resets": {
     "available": 0,
     "grants": [],
     "next_grant_id": null,
     "cooldown_until": null,
     "eligible": null,
     "auto_redeem": false,
     "checked_at": null,
     "limits_reached": [],
     "at_wall": false,
     "wall": [],
     "weekly_utilization": 0.6,
     "weekly_renews_at": 1797854400,
     "renews_soon": false,
     "recommended": false,
     "recommended_grant_id": null,
     "advice": "not at its limit"
    },
    "sources": {
     "seven_day": {
      "state": "estimated",
      "used_percent": 60.0,
      "pool_percent": 0.0,
      "elsewhere_percent": 60.0,
      "elsewhere_low": 60.0,
      "elsewhere_high": 60.0,
      "evidence_percent": 59.0,
      "confidence": "high",
      "no_pool_use": true,
      "period_start": 1797249600
     }
    }
   },
   {
    "name": "work@example.com ☁",
    "enabled": true,
    "status": "active",
    "state": "available",
    "blocked_until": null,
    "serving": true,
    "preferred": true,
    "windows": [
     {
      "id": "five_hour",
      "kind": "session",
      "label": "5h",
      "used_percent": 26.0,
      "resets_at": 1797441600,
      "window_minutes": 300,
      "observed_at": 1797423794
     },
     {
      "id": "seven_day",
      "kind": "weekly",
      "label": "7d",
      "used_percent": 61.0,
      "resets_at": 1797919200,
      "window_minutes": 10080,
      "observed_at": 1797423794
     },
     {
      "id": "seven_day_fable",
      "kind": "weekly_model",
      "label": "Fable",
      "used_percent": 74.0,
      "resets_at": 1797919200,
      "window_minutes": 10080,
      "observed_at": 1797423794
     }
    ],
    "limit_status": "allowed",
    "weekly_state": "normal",
    "cooling_until": null,
    "in_flight": 4,
    "probe_failures": 0,
    "probe_error_status": null,
    "refresh_failed": false,
    "observed_at": 1797423794,
    "priority": 0.0,
    "reserve": null,
    "resets": {
     "available": 0,
     "grants": [],
     "next_grant_id": null,
     "cooldown_until": null,
     "eligible": true,
     "auto_redeem": false,
     "checked_at": 1797423722,
     "limits_reached": [],
     "at_wall": false,
     "wall": [],
     "weekly_utilization": 0.61,
     "weekly_renews_at": 1797919200,
     "renews_soon": false,
     "recommended": false,
     "recommended_grant_id": null,
     "advice": "not at its limit"
    },
    "sources": {
     "five_hour": {
      "state": "estimated",
      "used_percent": 26.0,
      "pool_percent": 17.2,
      "elsewhere_percent": 8.8,
      "elsewhere_low": 6.0,
      "elsewhere_high": 11.5,
      "evidence_percent": 0.0,
      "confidence": "high",
      "period_start": 1797423600
     },
     "seven_day": {
      "state": "estimated",
      "used_percent": 61.0,
      "pool_percent": 57.9,
      "elsewhere_percent": 3.1,
      "elsewhere_low": 0.7,
      "elsewhere_high": 6.4,
      "evidence_percent": 0.7,
      "confidence": "high",
      "period_start": 1797314400
     }
    }
   }
  ],
  "current_account": "work@example.com ☁",
  "preferred_account": "work@example.com ☁",
  "routing_mode": "preferred",
  "switch_threshold": 90.0,
  "exhausted": false,
  "resumes_at": null,
  "observed_at": 1797423794,
  "checked_at": 1797423795,
  "stale": false,
  "error": null,
  "error_status": null,
  "resets_supported": true,
  "reset_claim_guard_secs": 43200
 }
}
"""#

    static let providerUsage = #"""
{
 "grok": {
  "state": "ok",
  "message": null,
  "checked_at": 1797423828,
  "snapshot": {
   "agent": "grok",
   "windows": [],
   "plan_label": "X Premium+",
   "status": null,
   "observed_at": 1797423828,
   "source": "asked",
   "balances": [
    {
     "id": "pay_as_you_go",
     "unit": "usd",
     "remaining": 0.0,
     "used": 0.0,
     "limit": 0.0,
     "unlimited": false
    },
    {
     "id": "prepaid",
     "unit": "usd",
     "remaining": 0.0,
     "used": null,
     "limit": null,
     "unlimited": false
    }
   ]
  }
 },
 "antigravity": {
  "state": "ok",
  "message": null,
  "checked_at": 1797423828,
  "groups": [
   {
    "name": "Gemini Models",
    "description": "Models within this group: Gemini 4 Neon, Gemini 4 Carbon, Gemini 4 Hydrogen, Orchestrator (Neon), Orchestrator (Carbon), Orchestrator (Argon)",
    "models": [
     "Gemini 4 Neon",
     "Gemini 4 Carbon",
     "Gemini 4 Hydrogen",
     "Orchestrator (Neon)",
     "Orchestrator (Carbon)",
     "Orchestrator (Argon)"
    ],
    "buckets": [
     {
      "id": "gemini-weekly",
      "kind": "weekly",
      "window": "weekly",
      "label": "Weekly Limit Remaining",
      "remaining_percent": 94.29012537002563,
      "resets_at": 1797802563,
      "disabled": false
     },
     {
      "id": "gemini-5h",
      "kind": "five_hour",
      "window": "5h",
      "label": "Five Hour Limit Remaining",
      "remaining_percent": 100.0,
      "resets_at": 1797441832,
      "disabled": false
     }
    ]
   },
   {
    "name": "Claude and GPT models",
    "description": "Models within this group: Claude Opus 5.5, Claude Sonnet 5.5",
    "models": [
     "Claude Opus 5.5",
     "Claude Sonnet 5.5"
    ],
    "buckets": [
     {
      "id": "3p-weekly",
      "kind": "weekly",
      "window": "weekly",
      "label": "Weekly Limit Remaining",
      "remaining_percent": 100.0,
      "resets_at": null,
      "disabled": false
     },
     {
      "id": "3p-5h",
      "kind": "five_hour",
      "window": "5h",
      "label": "Five Hour Limit Remaining",
      "remaining_percent": 100.0,
      "resets_at": null,
      "disabled": false
     }
    ]
   }
  ],
  "raw_lines": [],
  "command": "agy usage --output-format json",
  "agent_enabled": true
 },
 "mistral": {
  "settings": {
   "monthly_credits_usd": 500.0,
   "billing_day": 1
  },
  "configured": true,
  "period_start": 1796076000,
  "resets_at": 1798754400,
  "spent_usd": 17.21529036,
  "used_percent": 3.443058072,
  "status": "ok",
  "models": [
   {
    "model": "zai-glm-5-3",
    "calls": 502,
    "input_tokens": 5277379,
    "output_tokens": 266291,
    "cache_read_tokens": 61823424,
    "cache_write_tokens": 0,
    "cost_usd": 17.21529036
   }
  ],
  "unpriced_tokens": 0,
  "calls": 502,
  "sessions": 14,
  "last_used_at": 1797082547,
  "previous_period_calls": 0,
  "prices_as_of": "2026-12-07",
  "console_url": "https://console.mistral.ai/usage",
  "checked_at": 1797423838
 },
 "mistral_vibe": {
  "state": "ok",
  "message": null,
  "checked_at": 1797423828,
  "allowance": {
   "account_status": "ready",
   "plan_kind": "chat",
   "plan_name": "INDIVIDUAL",
   "plan_title": "Pro",
   "used_percent": 0.00925574,
   "resets_at": 1798761600,
   "payg_enabled": false
  }
 },
 "unreported": [
  {
   "agent_type": "pi",
   "tokens_7d": 14412447,
   "tokens_30d": 168820845,
   "sessions_30d": 19,
   "last_used_at": 1797082547
  }
 ]
}
"""#

    static let limitResets = #"""
{
 "providers": [
  {
   "provider": "codex",
   "available": 1,
   "items": [
    {
     "id": "RateLimitResetCredit_155fa525d174819180ffe37c25e80e15",
     "kind": "full",
     "label": "Full reset",
     "description": "Thanks for using Codex! You've been granted one free rate limit reset.",
     "count": 1,
     "expires_at": 1798265691
    }
   ],
   "source": "codex_app_server",
   "account": "codex@example.com",
   "error": null,
   "fetched_at": 1797423841
  }
 ]
}
"""#

    static let manageInfo = #"""
{
 "available": true,
 "reload": "idle"
}
"""#
}
