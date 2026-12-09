"""Run-rate estimation from inventory x unit prices. Pure functions.

Unit prices come from the AWS Price List API (free) and are cached; the
fallback table below is used when the API is unavailable. Prices are USD,
on-demand, ap-south-1, and are estimates only.
"""

from __future__ import annotations

from typing import Any

HOURS_PER_MONTH = 730

FALLBACK_PRICES: dict[str, float] = {
    "ec2:t3.micro:hour": 0.0112,
    "ebs:gp3:gb_month": 0.0912,
    "ipv4:public:hour": 0.005,
    "alb:hour": 0.0239,
}

FREE_TIER_EC2_HOURS = 750


def estimate_run_rate(inventory: dict[str, Any], prices: dict[str, float] | None = None) -> dict[str, Any]:
    """Return hourly/monthly estimates broken down by env and service.

    inventory = {"<env>": {"instances": {"t3.micro": 1}, "ebs_gb": 8, "public_ipv4": 1, "albs": 0}}
    """
    p = {**FALLBACK_PRICES, **(prices or {})}
    by_env: dict[str, dict[str, float]] = {}
    total_hourly = 0.0

    for env, inv in inventory.items():
        ec2 = sum(count * p.get(f"ec2:{itype}:hour", 0.0) for itype, count in inv.get("instances", {}).items())
        ebs = inv.get("ebs_gb", 0) * p["ebs:gp3:gb_month"] / HOURS_PER_MONTH
        ipv4 = inv.get("public_ipv4", 0) * p["ipv4:public:hour"]
        alb = inv.get("albs", 0) * p["alb:hour"]
        hourly = ec2 + ebs + ipv4 + alb
        total_hourly += hourly
        by_env[env] = {
            "ec2": round(ec2 * HOURS_PER_MONTH, 2),
            "ebs": round(ebs * HOURS_PER_MONTH, 2),
            "ipv4": round(ipv4 * HOURS_PER_MONTH, 2),
            "alb": round(alb * HOURS_PER_MONTH, 2),
            "hourly": round(hourly, 4),
        }

    return {
        "hourly": round(total_hourly, 4),
        "daily": round(total_hourly * 24, 2),
        "monthly": round(total_hourly * HOURS_PER_MONTH, 2),
        "byEnv": by_env,
    }


def free_tier_hours_status(hours_used: float, day_of_month: int, days_in_month: int) -> dict[str, Any]:
    """Linear forecast of EC2 free-tier hours for the month."""
    forecast = hours_used / max(day_of_month, 1) * days_in_month
    pct = hours_used / FREE_TIER_EC2_HOURS * 100
    level = "ok" if pct < 80 else ("warning" if pct < 100 else "danger")
    return {
        "used": round(hours_used, 1),
        "limit": FREE_TIER_EC2_HOURS,
        "percent": round(pct, 1),
        "forecast": round(forecast, 1),
        "forecastPercent": round(forecast / FREE_TIER_EC2_HOURS * 100, 1),
        "level": level,
    }
