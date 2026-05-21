"""Lightweight AKShare-compatible A-share data helpers for the mobile app.

This module intentionally implements the subset needed by the teaching Agent.
It keeps the familiar `import akshare as ak` API while avoiding unsupported
AKShare Android dependencies such as aiohttp/jsonpath.
"""

from __future__ import annotations

import datetime as _dt
import json
import time
from typing import Any

import pandas as pd
import requests


_EASTMONEY_KLINE_URL = "https://push2his.eastmoney.com/api/qt/stock/kline/get"


def stock_zh_a_hist(
    symbol: str = "000001",
    period: str = "daily",
    start_date: str = "19700101",
    end_date: str = "20500101",
    adjust: str = "",
    timeout: int = 15,
) -> pd.DataFrame:
    """Fetch A-share historical K-line data using Eastmoney's public endpoint.

    Compatible with AKShare's common `stock_zh_a_hist` columns:
    日期, 股票代码, 开盘, 收盘, 最高, 最低, 成交量, 成交额, 振幅, 涨跌幅, 涨跌额, 换手率
    """

    market_symbol = _normalize_market_symbol(symbol)
    klt = _period_to_klt(period)
    fqt = _adjust_to_fqt(adjust)
    params = {
        "secid": market_symbol,
        "fields1": "f1,f2,f3,f4,f5,f6",
        "fields2": "f51,f52,f53,f54,f55,f56,f57,f58,f59,f60,f61",
        "klt": klt,
        "fqt": fqt,
        "beg": _normalize_date(start_date),
        "end": _normalize_date(end_date),
        "lmt": "1000000",
        "_": str(int(time.time() * 1000)),
    }
    response = requests.get(_EASTMONEY_KLINE_URL, params=params, timeout=timeout)
    response.raise_for_status()
    payload: dict[str, Any] = response.json()
    data = payload.get("data") or {}
    klines = data.get("klines") or []
    rows = []
    for item in klines:
        fields = item.split(",")
        if len(fields) < 11:
            continue
        rows.append(
            {
                "日期": fields[0],
                "股票代码": symbol,
                "开盘": _to_float(fields[1]),
                "收盘": _to_float(fields[2]),
                "最高": _to_float(fields[3]),
                "最低": _to_float(fields[4]),
                "成交量": _to_float(fields[5]),
                "成交额": _to_float(fields[6]),
                "振幅": _to_float(fields[7]),
                "涨跌幅": _to_float(fields[8]),
                "涨跌额": _to_float(fields[9]),
                "换手率": _to_float(fields[10]),
            }
        )
    return pd.DataFrame(rows)


def stock_zh_index_daily(symbol: str = "sh000001", timeout: int = 15) -> pd.DataFrame:
    """Fetch index daily data with an AKShare-like function name."""

    clean = symbol.lower().replace("sh", "").replace("sz", "")
    df = stock_zh_a_hist(symbol=clean, start_date="19900101", end_date=_today(), timeout=timeout)
    if df.empty:
        return pd.DataFrame(columns=["date", "open", "close", "high", "low", "volume"])
    return pd.DataFrame(
        {
            "date": pd.to_datetime(df["日期"]),
            "open": df["开盘"],
            "close": df["收盘"],
            "high": df["最高"],
            "low": df["最低"],
            "volume": df["成交量"],
        }
    )


def _normalize_market_symbol(symbol: str) -> str:
    clean = str(symbol).strip().lower()
    if clean.startswith("sh"):
        return f"1.{clean[2:]}"
    if clean.startswith("sz"):
        return f"0.{clean[2:]}"
    if clean.startswith("bj"):
        return f"0.{clean[2:]}"
    if clean.startswith(("5", "6", "9")):
        return f"1.{clean}"
    return f"0.{clean}"


def _period_to_klt(period: str) -> int:
    normalized = str(period).strip().lower()
    return {
        "daily": 101,
        "weekly": 102,
        "monthly": 103,
        "day": 101,
        "week": 102,
        "month": 103,
    }.get(normalized, 101)


def _adjust_to_fqt(adjust: str) -> int:
    normalized = str(adjust).strip().lower()
    if normalized in {"qfq", "前复权"}:
        return 1
    if normalized in {"hfq", "后复权"}:
        return 2
    return 0


def _normalize_date(value: str) -> str:
    text = str(value).strip().replace("-", "")
    if len(text) == 8 and text.isdigit():
        return text
    return _today()


def _today() -> str:
    return _dt.date.today().strftime("%Y%m%d")


def _to_float(value: str) -> float | None:
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def __getattr__(name: str) -> Any:
    raise NotImplementedError(
        f"移动端内置 akshare 兼容层暂未实现 {name}。"
        "当前已支持 stock_zh_a_hist 和 stock_zh_index_daily。"
    )
