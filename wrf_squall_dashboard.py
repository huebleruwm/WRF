#!/usr/bin/env python3
"""Dash viewer for the idealized WRF squall-line cloud case.

Run from the WRF repo root:

    python wrf_squall_dashboard.py

Then open:

    http://127.0.0.1:8061
"""

from __future__ import annotations

import argparse
import base64
import io
import os
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path

os.environ.setdefault("MPLCONFIGDIR", "/tmp/matplotlib-wrf-squall")

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import netCDF4
import numpy as np
import plotly.graph_objects as go
from dash import Dash, Input, Output, State, dcc, html
from plotly.subplots import make_subplots


DEFAULT_GLOB = "install_squall2d_cloud_gnu13_cpp/test/em_squall2d_x_cloud/wrfout_d01_*"
G = 9.80665
DEFAULT_Y_MODE = "mean"
Y_MODE_LABELS = {
    "mean": "Y mean",
    "south": "South row",
    "north": "North row",
}
SLICE_TOOLTIP = (
    "Controls the WRF south_north dimension: Y mean averages all y rows, "
    "South row selects the first y row, and North row selects the last y row. "
    "The idealized squall case is nearly 2D, so these can be numerically identical."
)


@dataclass(frozen=True)
class FieldSpec:
    source: str
    label: str
    units: str
    scale: float = 1.0
    colorscale: str = "Viridis"
    zmin: float | None = None
    zmax: float | None = None
    contour_size: float | None = None


FIELD_SPECS: dict[str, FieldSpec] = {
    "QCLOUD": FieldSpec("QCLOUD", "Cloud water", "g/kg", 1000.0, "Blues", 0.0),
    "QRAIN": FieldSpec("QRAIN", "Rain water", "g/kg", 1000.0, "Teal", 0.0),
    "QVAPOR": FieldSpec("QVAPOR", "Water vapor", "g/kg", 1000.0, "Viridis"),
    "W": FieldSpec("W", "Vertical velocity", "m/s", 1.0, "RdBu", contour_size=5.0),
    "THETA": FieldSpec("T", "Potential temperature", "K", 1.0, "Thermal"),
    "PRESSURE": FieldSpec("P", "Pressure", "hPa", 0.01, "Cividis"),
    "CLDFRA": FieldSpec("CLDFRA", "Cloud fraction", "1", 1.0, "Blues", 0.0, 1.0),
}

DEFAULT_FIELDS = ["QCLOUD", "QRAIN", "QVAPOR", "W", "THETA", "PRESSURE", "CLDFRA"]
FIELD_VALUE_SEP = "||"

MPL_CMAPS = {
    "Blues": "Blues",
    "Teal": "PuBuGn",
    "Viridis": "viridis",
    "RdBu": "RdBu_r",
    "Thermal": "plasma",
    "Cividis": "cividis",
}


def discover_paths(glob_pattern: str) -> list[str]:
    return [str(path) for path in sorted(Path(".").glob(glob_pattern)) if path.is_file()]


def file_signature(path: str) -> dict[str, int | str]:
    stat = Path(path).stat()
    return {"path": path, "size": stat.st_size, "mtime_ns": stat.st_mtime_ns}


def path_label(path: str) -> str:
    parent = Path(path).parent.name
    try:
        stat = Path(path).stat()
    except OSError:
        return parent
    return f"{parent} - {stat.st_size / 1_000_000:.1f} MB"


def read_case(path: str) -> dict[str, object]:
    sig = file_signature(path)
    return _read_case_cached(path, int(sig["size"]), int(sig["mtime_ns"]))


@lru_cache(maxsize=16)
def _read_case_cached(path: str, size: int, mtime_ns: int) -> dict[str, object]:
    with netCDF4.Dataset(path) as ds:
        attrs = {name: getattr(ds, name) for name in ds.ncattrs()}
        dims = {name: len(dim) for name, dim in ds.dimensions.items()}
        variables: dict[str, np.ndarray] = {}
        var_attrs: dict[str, dict[str, str]] = {}

        needed = {
            "Times",
            "QCLOUD",
            "QRAIN",
            "QVAPOR",
            "CLDFRA",
            "RAINNC",
            "W",
            "T",
            "P",
            "PB",
            "PH",
            "PHB",
        }
        for name in needed:
            if name not in ds.variables:
                continue
            raw = ds.variables[name][:]
            if name == "Times":
                variables[name] = raw
            else:
                arr = np.ma.asarray(raw)
                variables[name] = np.asarray(arr.filled(np.nan) if np.ma.is_masked(arr) else arr, dtype=float)
            var_attrs[name] = {
                key: str(getattr(ds.variables[name], key))
                for key in ds.variables[name].ncattrs()
            }

    return {
        "path": path,
        "attrs": attrs,
        "dims": dims,
        "variables": variables,
        "var_attrs": var_attrs,
    }


def times(case: dict[str, object]) -> list[str]:
    raw = case["variables"].get("Times")  # type: ignore[index, union-attr]
    if raw is None:
        count = int(case["dims"].get("Time", 1))  # type: ignore[index, union-attr]
        return [str(i) for i in range(count)]

    out: list[str] = []
    for row in raw:  # type: ignore[union-attr]
        chars = []
        for item in row:
            chars.append(item.decode("ascii") if isinstance(item, bytes) else str(item))
        out.append("".join(chars).strip())
    return out


def slider_marks(labels: list[str], max_marks: int = 12) -> dict[int, str]:
    if not labels:
        return {0: "0"}
    if len(labels) <= max_marks:
        return {i: label[-8:] for i, label in enumerate(labels)}
    stride = max(1, int(np.ceil((len(labels) - 1) / (max_marks - 1))))
    marks = {i: labels[i][-8:] for i in range(0, len(labels), stride)}
    marks[len(labels) - 1] = labels[-1][-8:]
    return marks


def decode_field_value(value: str | None) -> str:
    if value is None:
        return ""
    return value.split(FIELD_VALUE_SEP, 1)[0]


def available_field_names(case: dict[str, object]) -> list[str]:
    vars_map = case["variables"]  # type: ignore[assignment]
    names = []
    for name in DEFAULT_FIELDS:
        spec = FIELD_SPECS[name]
        if name in ("THETA", "PRESSURE"):
            if name == "THETA" and "T" not in vars_map:
                continue
            if name == "PRESSURE" and ("P" not in vars_map or "PB" not in vars_map):
                continue
        elif spec.source not in vars_map:
            continue
        names.append(name)
    return names


def default_field_name(case: dict[str, object]) -> str:
    names = available_field_names(case)
    return "QCLOUD" if "QCLOUD" in names else names[0]


def available_field_options(case: dict[str, object]) -> list[dict[str, str]]:
    options = []
    for name in available_field_names(case):
        spec = FIELD_SPECS[name]
        options.append({"label": f"{spec.label} ({spec.units})", "value": name})
    return options


def select_field_for_case(case: dict[str, object], requested_field: str | None) -> str:
    requested = decode_field_value(requested_field)
    return requested if requested in available_field_names(case) else default_field_name(case)


def select_time_for_case(path: str, previous_path: str | None, previous_time_idx: int | None) -> int:
    labels = times(read_case(path))
    if not labels:
        return 0

    fallback = min(max(int(previous_time_idx or 0), 0), len(labels) - 1)
    if not previous_path or previous_path == path:
        return fallback

    try:
        previous_labels = times(read_case(previous_path))
    except OSError:
        return fallback

    if previous_time_idx is None or previous_time_idx < 0 or previous_time_idx >= len(previous_labels):
        return fallback

    previous_label = previous_labels[previous_time_idx]
    try:
        return labels.index(previous_label)
    except ValueError:
        return fallback


def case_control_state(
    path: str,
    requested_field: str | None,
    previous_path: str | None,
    previous_time_idx: int | None,
) -> tuple[list[dict[str, str]], str, int, dict[int, str], int, str]:
    case = read_case(path)
    labels = times(case)
    max_time = max(len(labels) - 1, 0)
    time_idx = min(select_time_for_case(path, previous_path, previous_time_idx), max_time)
    return (
        available_field_options(case),
        select_field_for_case(case, requested_field),
        max_time,
        slider_marks(labels),
        time_idx,
        path,
    )


def valid_y_mode(y_mode: str | None) -> str:
    return y_mode if y_mode in Y_MODE_LABELS else DEFAULT_Y_MODE


def slice_label(y_mode: str | None) -> str:
    return Y_MODE_LABELS[valid_y_mode(y_mode)]


def x_km(case: dict[str, object], staggered: bool = False) -> np.ndarray:
    attrs = case["attrs"]  # type: ignore[assignment]
    dims = case["dims"]  # type: ignore[assignment]
    dx = float(attrs.get("DX", 1.0))
    nx_name = "west_east_stag" if staggered else "west_east"
    nx = int(dims.get(nx_name, dims.get("west_east", 1)))
    return np.arange(nx, dtype=float) * dx / 1000.0


def choose_y(arr: np.ndarray, y_mode: str) -> np.ndarray:
    y_mode = valid_y_mode(y_mode)
    if arr.ndim < 3:
        return arr
    if y_mode == "mean":
        return np.nanmean(arr, axis=-2)
    if y_mode == "south":
        return arr[..., 0, :]
    if y_mode == "north":
        return arr[..., -1, :]
    return np.nanmean(arr, axis=-2)


def height_arrays(case: dict[str, object], time_idx: int, y_mode: str) -> tuple[np.ndarray, np.ndarray]:
    vars_map = case["variables"]  # type: ignore[assignment]
    zstag = (vars_map["PH"][time_idx] + vars_map["PHB"][time_idx]) / G
    zstag = zstag - zstag[0:1, :, :]
    zstag_slice = choose_y(zstag, y_mode)
    if zstag_slice.ndim == 2:
        zstag_profile = np.nanmean(zstag_slice, axis=-1) / 1000.0
    else:
        zstag_profile = np.asarray(zstag_slice, dtype=float) / 1000.0
    zmass_profile = 0.5 * (zstag_profile[:-1] + zstag_profile[1:])
    return zmass_profile, zstag_profile


def field_array(case: dict[str, object], field_name: str) -> np.ndarray:
    vars_map = case["variables"]  # type: ignore[assignment]
    if field_name == "THETA":
        return vars_map["T"] + 300.0
    if field_name == "PRESSURE":
        return vars_map["P"] + vars_map["PB"]
    return vars_map[FIELD_SPECS[field_name].source]


def time_y_section(case: dict[str, object], field_name: str, time_idx: int, y_mode: str) -> np.ndarray:
    arr = field_array(case, field_name)[time_idx]
    if field_name == "PRESSURE":
        arr = arr * FIELD_SPECS[field_name].scale
    else:
        arr = arr * FIELD_SPECS[field_name].scale
    return choose_y(arr, y_mode)


def surface_series(case: dict[str, object], var_name: str, y_mode: str) -> np.ndarray:
    vars_map = case["variables"]  # type: ignore[assignment]
    arr = vars_map[var_name]
    return choose_y(arr, y_mode)


def finite_stats(arr: np.ndarray) -> dict[str, float]:
    vals = arr[np.isfinite(arr)]
    if vals.size == 0:
        return {"min": np.nan, "max": np.nan, "mean": np.nan, "std": np.nan}
    return {
        "min": float(np.nanmin(vals)),
        "max": float(np.nanmax(vals)),
        "mean": float(np.nanmean(vals)),
        "std": float(np.nanstd(vals)),
    }


def fmt(value: float, units: str = "") -> str:
    if not np.isfinite(value):
        return "n/a"
    if abs(value) >= 100:
        text = f"{value:.1f}"
    elif abs(value) >= 10:
        text = f"{value:.2f}"
    elif abs(value) >= 1:
        text = f"{value:.3f}"
    elif value == 0:
        text = "0"
    else:
        text = f"{value:.3g}"
    return f"{text} {units}".strip()


def metric_card(label: str, value: str, sub: str = "") -> html.Div:
    return html.Div(
        [html.Div(label, className="metric-label"), html.Div(value, className="metric-value"), html.Div(sub, className="metric-sub")],
        className="metric",
    )


def make_metrics(case: dict[str, object], time_idx: int, y_mode: str) -> list[html.Div]:
    all_times = times(case)
    qc = time_y_section(case, "QCLOUD", time_idx, y_mode)
    qr = time_y_section(case, "QRAIN", time_idx, y_mode)
    w = time_y_section(case, "W", time_idx, y_mode)
    rain = surface_series(case, "RAINNC", y_mode)[time_idx]

    return [
        metric_card("Time", all_times[time_idx][-8:], all_times[time_idx]),
        metric_card("Max Cloud Water", fmt(float(np.nanmax(qc)), "g/kg"), "QCLOUD"),
        metric_card("Max Rain Water", fmt(float(np.nanmax(qr)), "g/kg"), "QRAIN"),
        metric_card("Max |W|", fmt(float(np.nanmax(np.abs(w))), "m/s"), "vertical motion"),
        metric_card("Max Surface Rain", fmt(float(np.nanmax(rain)), "mm"), "RAINNC"),
    ]


def plot_cross_section(case: dict[str, object], field_name: str, time_idx: int, y_mode: str, overlays: list[str]) -> go.Figure:
    spec = FIELD_SPECS[field_name]
    field = time_y_section(case, field_name, time_idx, y_mode)
    z_mass, z_stag = height_arrays(case, time_idx, y_mode)
    x = x_km(case)
    z = z_stag if field_name == "W" else z_mass
    all_times = times(case)

    if field.shape[0] != len(z):
        z = np.arange(field.shape[0], dtype=float)
    if field.shape[-1] != len(x):
        x = np.arange(field.shape[-1], dtype=float)

    x_range, y_range, focused = cross_section_ranges(field_name, field, x, z)

    fig = go.Figure()
    fig.add_trace(
        go.Contour(
            x=x,
            y=z,
            z=field,
            contours={"coloring": "fill"},
            line={"width": 0},
            ncontours=32,
            colorscale=spec.colorscale,
            zmin=spec.zmin,
            zmax=spec.zmax,
            colorbar={"title": spec.units},
            hovertemplate="x=%{x:.2f} km<br>z=%{y:.2f} km<br>%{z:.4g} " + spec.units + "<extra></extra>",
        )
    )

    if "w_contours" in overlays and field_name != "W":
        w = time_y_section(case, "W", time_idx, y_mode)
        wx = x_km(case, staggered=False)
        wz = z_stag
        if w.shape[0] == len(wz):
            fig.add_trace(
                go.Contour(
                    x=wx,
                    y=wz,
                    z=w,
                    contours={
                        "start": -40,
                        "end": 40,
                        "size": 5,
                        "coloring": "none",
                    },
                    line={"color": "rgba(20, 24, 31, 0.65)", "width": 1},
                    showscale=False,
                    hoverinfo="skip",
                    name="W contours",
                )
            )

    if "cloud_outline" in overlays and field_name != "QCLOUD":
        qc = time_y_section(case, "QCLOUD", time_idx, y_mode)
        fig.add_trace(
            go.Contour(
                x=x_km(case),
                y=z_mass,
                z=qc,
                contours={"start": 0.01, "end": 4.0, "size": 0.5, "coloring": "none"},
                line={"color": "rgba(255, 255, 255, 0.85)", "width": 1.5},
                showscale=False,
                hoverinfo="skip",
                name="cloud outline",
            )
        )

    fig.update_layout(
        title=f"{spec.label} x-z cross-section - {all_times[time_idx]} - {slice_label(y_mode)}{' - storm focus' if focused else ''}",
        xaxis_title="Distance x (km)",
        yaxis_title="Height AGL (km)",
        margin={"l": 70, "r": 30, "t": 58, "b": 58},
        template="plotly_white",
        height=560,
        paper_bgcolor="white",
        plot_bgcolor="white",
        font={"family": "Inter, system-ui, -apple-system, BlinkMacSystemFont, Segoe UI, sans-serif"},
    )
    fig.update_xaxes(range=x_range)
    fig.update_yaxes(range=y_range)
    return fig


def cross_section_ranges(field_name: str, field: np.ndarray, x: np.ndarray, z: np.ndarray) -> tuple[list[float], list[float], bool]:
    x_extent = [float(np.nanmin(x)), float(np.nanmax(x))]
    z_top = min(20.5, float(np.nanmax(z)) if np.isfinite(z).any() else 20.0)
    y_extent = [0.0, z_top]

    if field_name in ("QCLOUD", "QRAIN"):
        mask = field > 0.01
    elif field_name == "CLDFRA":
        mask = field > 0.01
    elif field_name == "W":
        mask = np.abs(field) > 2.0
    else:
        return x_extent, y_extent, False

    if not np.any(mask):
        return x_extent, [0.0, min(8.0, z_top)], False

    zi, xi = np.where(mask)
    x_lo = max(x_extent[0], float(x[int(np.nanmin(xi))]) - 8.0)
    x_hi = min(x_extent[1], float(x[int(np.nanmax(xi))]) + 8.0)
    z_hi = min(z_top, max(8.0, float(z[int(np.nanmax(zi))]) + 2.0))
    return [x_lo, x_hi], [0.0, z_hi], True


def color_limits(field_name: str, field: np.ndarray, spec: FieldSpec) -> tuple[float | None, float | None]:
    finite = field[np.isfinite(field)]
    if finite.size == 0:
        return spec.zmin, spec.zmax

    if field_name == "W":
        limit = max(1.0, float(np.nanpercentile(np.abs(finite), 99.5)))
        return -limit, limit

    vmin = spec.zmin
    vmax = spec.zmax
    if vmax is None:
        vmax = float(np.nanpercentile(finite, 99.7))
        if vmax <= 0:
            vmax = float(np.nanmax(finite))
        if vmax <= 0:
            vmax = 1.0
    return vmin, vmax


def plot_cross_section_image(case: dict[str, object], field_name: str, time_idx: int, y_mode: str, overlays: list[str]) -> str:
    spec = FIELD_SPECS[field_name]
    field = time_y_section(case, field_name, time_idx, y_mode)
    z_mass, z_stag = height_arrays(case, time_idx, y_mode)
    x = x_km(case)
    z = z_stag if field_name == "W" else z_mass

    if field.shape[0] != len(z):
        z = np.arange(field.shape[0], dtype=float)
    if field.shape[-1] != len(x):
        x = np.arange(field.shape[-1], dtype=float)

    x_range, y_range, focused = cross_section_ranges(field_name, field, x, z)
    vmin, vmax = color_limits(field_name, field, spec)
    cmap = MPL_CMAPS.get(spec.colorscale, "viridis")

    fig, ax = plt.subplots(figsize=(9.5, 5.2), dpi=145)
    fig.patch.set_facecolor("white")
    ax.set_facecolor("white")
    mesh = ax.pcolormesh(x, z, field, shading="auto", cmap=cmap, vmin=vmin, vmax=vmax)

    if "w_contours" in overlays and field_name != "W":
        w = time_y_section(case, "W", time_idx, y_mode)
        if w.shape == (len(z_stag), len(x)):
            levels = [level for level in np.arange(-40, 45, 5) if level != 0]
            ax.contour(x, z_stag, w, levels=levels, colors="#1f2933", linewidths=0.55, alpha=0.55)

    if "cloud_outline" in overlays and field_name != "QCLOUD":
        qc = time_y_section(case, "QCLOUD", time_idx, y_mode)
        if qc.shape == (len(z_mass), len(x)) and np.nanmax(qc) > 0.01:
            ax.contour(x, z_mass, qc, levels=[0.01], colors="white", linewidths=1.4)

    all_times = times(case)
    focus_label = " - storm focus" if focused else ""
    ax.set_title(
        f"{spec.label} x-z cross-section - {all_times[time_idx]} - {slice_label(y_mode)}{focus_label}",
        loc="left",
        fontsize=11,
        pad=10,
    )
    ax.set_xlabel("Distance x (km)")
    ax.set_ylabel("Height AGL (km)")
    ax.set_xlim(x_range)
    ax.set_ylim(y_range)
    ax.grid(color="#dfe7f1", linewidth=0.7, alpha=0.65)
    cbar = fig.colorbar(mesh, ax=ax, pad=0.018)
    cbar.set_label(spec.units)
    fig.tight_layout()

    buffer = io.BytesIO()
    fig.savefig(buffer, format="png", facecolor="white")
    plt.close(fig)
    encoded = base64.b64encode(buffer.getvalue()).decode("ascii")
    return f"data:image/png;base64,{encoded}"


def cross_section_panel(case: dict[str, object], field_name: str, time_idx: int, y_mode: str, overlays: list[str]) -> html.Div:
    spec = FIELD_SPECS[field_name]
    return html.Div(
        [
            html.Img(
                src=plot_cross_section_image(case, field_name, time_idx, y_mode, overlays),
                className="cross-section-img",
                alt=f"{spec.label} x-z cross-section",
            ),
            html.Div(
                "Main panel is a server-rendered x-z slice: horizontal distance versus height above ground.",
                className="cross-section-caption",
            ),
        ]
    )


def plot_surface(case: dict[str, object], time_idx: int, y_mode: str) -> go.Figure:
    x = x_km(case)
    rain = surface_series(case, "RAINNC", y_mode)[time_idx]
    qcloud = field_array(case, "QCLOUD") * 1000.0
    qc_column = np.nanmax(choose_y(qcloud[time_idx], y_mode), axis=0)
    qrain = field_array(case, "QRAIN") * 1000.0
    qr_column = np.nanmax(choose_y(qrain[time_idx], y_mode), axis=0)

    fig = make_subplots(specs=[[{"secondary_y": True}]])
    fig.add_trace(
        go.Scatter(x=x, y=rain, mode="lines", line={"color": "#2f6f5e", "width": 3}, name="Surface rain"),
        secondary_y=False,
    )
    fig.add_trace(
        go.Scatter(x=x, y=qc_column, mode="lines", line={"color": "#356fb3", "width": 2}, name="Column max cloud"),
        secondary_y=True,
    )
    fig.add_trace(
        go.Scatter(x=x, y=qr_column, mode="lines", line={"color": "#8b4d57", "width": 2}, name="Column max rain water"),
        secondary_y=True,
    )
    fig.update_layout(
        title=f"Surface rain and column maxima - {slice_label(y_mode)}",
        template="plotly_white",
        height=340,
        margin={"l": 62, "r": 58, "t": 52, "b": 52},
        legend={"orientation": "h", "yanchor": "bottom", "y": 1.02, "xanchor": "right", "x": 1},
        font={"family": "Inter, system-ui, -apple-system, BlinkMacSystemFont, Segoe UI, sans-serif"},
    )
    fig.update_xaxes(title_text="Distance x (km)")
    fig.update_yaxes(title_text="RAINNC (mm)", secondary_y=False)
    fig.update_yaxes(title_text="g/kg", secondary_y=True)
    return fig


def plot_hovmoller(case: dict[str, object], field_name: str, y_mode: str) -> go.Figure:
    spec = FIELD_SPECS[field_name]
    arr = field_array(case, field_name) * spec.scale
    arr = choose_y(arr, y_mode)
    if arr.ndim == 3:
        h = np.nanmax(arr, axis=1)
    elif arr.ndim == 2:
        h = arr
    else:
        h = np.asarray(arr).reshape((arr.shape[0], -1))
    labels = [t[-8:] for t in times(case)]
    fig = go.Figure(
        go.Heatmap(
            x=x_km(case),
            y=labels,
            z=h,
            colorscale=spec.colorscale,
            colorbar={"title": spec.units},
            hovertemplate="x=%{x:.2f} km<br>time=%{y}<br>%{z:.4g} " + spec.units + "<extra></extra>",
        )
    )
    fig.update_layout(
        title=f"Column maximum {spec.label.lower()} over time - {slice_label(y_mode)}",
        xaxis_title="Distance x (km)",
        yaxis_title="Time",
        template="plotly_white",
        height=340,
        margin={"l": 62, "r": 30, "t": 52, "b": 52},
        font={"family": "Inter, system-ui, -apple-system, BlinkMacSystemFont, Segoe UI, sans-serif"},
    )
    return fig


def plot_profile(case: dict[str, object], time_idx: int, y_mode: str) -> go.Figure:
    qc = time_y_section(case, "QCLOUD", time_idx, y_mode)
    z_mass, z_stag = height_arrays(case, time_idx, y_mode)
    w = time_y_section(case, "W", time_idx, y_mode)

    qc_profile = np.nanmax(qc, axis=1)
    w_profile = np.nanmax(w, axis=1)
    wmin_profile = np.nanmin(w, axis=1)

    fig = go.Figure()
    fig.add_trace(go.Scatter(x=qc_profile, y=z_mass, mode="lines", line={"color": "#356fb3", "width": 3}, name="max QCLOUD"))
    fig.add_trace(go.Scatter(x=w_profile, y=z_stag, mode="lines", line={"color": "#b66a2c", "width": 2}, name="max W", xaxis="x2"))
    fig.add_trace(go.Scatter(x=wmin_profile, y=z_stag, mode="lines", line={"color": "#8b4d57", "width": 2}, name="min W", xaxis="x2"))
    fig.update_layout(
        title=f"Vertical envelope - {slice_label(y_mode)}",
        template="plotly_white",
        height=340,
        margin={"l": 62, "r": 58, "t": 52, "b": 52},
        xaxis={"title": "QCLOUD (g/kg)", "side": "bottom"},
        xaxis2={"title": "W (m/s)", "overlaying": "x", "side": "top"},
        yaxis={"title": "Height AGL (km)", "range": [0, 20]},
        legend={"orientation": "h", "yanchor": "bottom", "y": 1.02, "xanchor": "right", "x": 1},
        font={"family": "Inter, system-ui, -apple-system, BlinkMacSystemFont, Segoe UI, sans-serif"},
    )
    return fig


STYLE = """
body {
  margin: 0;
  background: #f5f6f8;
  color: #20242c;
  font-family: Inter, system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
}
.shell {
  max-width: 1480px;
  margin: 0 auto;
  padding: 24px;
}
.topbar {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 18px;
  margin-bottom: 18px;
}
.title {
  font-size: 26px;
  line-height: 1.15;
  font-weight: 720;
  letter-spacing: 0;
}
.subtitle {
  margin-top: 6px;
  color: #69717f;
  font-size: 14px;
}
.controls {
  display: grid;
  grid-template-columns: minmax(280px, 1fr) minmax(240px, 0.72fr) minmax(230px, 0.62fr);
  gap: 12px;
  margin-bottom: 14px;
}
.control {
  background: white;
  border: 1px solid #dde2e8;
  border-radius: 8px;
  padding: 12px 14px;
}
.control-label {
  font-size: 12px;
  font-weight: 700;
  text-transform: uppercase;
  color: #68717e;
  margin-bottom: 8px;
  letter-spacing: .03em;
}
.label-row {
  display: flex;
  align-items: center;
  gap: 6px;
  margin-bottom: 8px;
}
.label-row .control-label {
  margin-bottom: 0;
}
.help-dot {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 16px;
  height: 16px;
  border: 1px solid #b8c2ce;
  border-radius: 999px;
  color: #52606d;
  font-size: 11px;
  font-weight: 700;
  cursor: help;
}
.segmented label {
  display: inline-flex;
  align-items: center;
  margin-right: 12px;
  white-space: nowrap;
}
.metrics {
  display: grid;
  grid-template-columns: repeat(5, minmax(130px, 1fr));
  gap: 12px;
  margin-bottom: 14px;
}
.metric {
  background: white;
  border: 1px solid #dde2e8;
  border-radius: 8px;
  padding: 12px 14px;
  min-height: 74px;
}
.metric-label {
  font-size: 12px;
  font-weight: 700;
  color: #69717f;
  text-transform: uppercase;
  letter-spacing: .03em;
}
.metric-value {
  font-size: 22px;
  font-weight: 730;
  margin-top: 5px;
  letter-spacing: 0;
}
.metric-sub {
  font-size: 12px;
  color: #7b8491;
  margin-top: 2px;
}
.grid-main {
  display: grid;
  grid-template-columns: minmax(0, 1.55fr) minmax(390px, 0.95fr);
  gap: 14px;
}
.panel {
  background: white;
  border: 1px solid #dde2e8;
  border-radius: 8px;
  padding: 8px;
}
.cross-section-img {
  display: block;
  width: 100%;
  border-radius: 6px;
}
.cross-section-caption {
  color: #69717f;
  font-size: 12px;
  padding: 6px 8px 2px;
}
.side {
  display: grid;
  gap: 14px;
}
.slider-wrap {
  background: white;
  border: 1px solid #dde2e8;
  border-radius: 8px;
  padding: 8px 18px 4px;
  margin-bottom: 14px;
}
@media (max-width: 1050px) {
  .controls, .grid-main, .metrics {
    grid-template-columns: 1fr;
  }
  .topbar {
    display: block;
  }
}
"""


def build_app(paths: list[str], glob_pattern: str | None = DEFAULT_GLOB) -> Dash:
    app = Dash(__name__)
    app.title = "WRF Squall Cloud Viewer"
    app.index_string = f"""
<!DOCTYPE html>
<html>
  <head>
    {{%metas%}}
    <title>{{%title%}}</title>
    {{%favicon%}}
    {{%css%}}
    <style>{STYLE}</style>
  </head>
  <body>
    {{%app_entry%}}
    <footer>
      {{%config%}}
      {{%scripts%}}
      {{%renderer%}}
    </footer>
  </body>
</html>
"""

    if not paths:
        app.layout = html.Div(
            className="shell",
            children=[
                html.Div("WRF Squall Cloud Viewer", className="title"),
                html.Div(f"No wrfout files matched {DEFAULT_GLOB}", className="subtitle"),
            ],
        )
        return app

    first_case = read_case(paths[0])
    time_labels = times(first_case)

    app.layout = html.Div(
        className="shell",
        children=[
            html.Div(
                className="topbar",
                children=[
                    html.Div(
                        [
                            html.Div("WRF Squall Cloud Viewer", className="title"),
                            html.Div("Idealized x-z cloud, rain, and vertical-motion diagnostics", className="subtitle"),
                        ]
                    ),
                    html.Div(
                        [
                            html.Div("Domain", className="control-label"),
                            html.Div(
                                "50 km x 0.5 km x 20 km, dx=250 m, Kessler microphysics",
                                className="subtitle",
                            ),
                        ],
                        className="control",
                    ),
                ],
            ),
            dcc.Store(id="active-path", data=paths[0]),
            html.Div(
                className="controls",
                children=[
                    html.Div(
                        className="control",
                        children=[
                            html.Div("File", className="control-label"),
                            dcc.Dropdown(
                                id="path",
                                options=[{"label": path_label(path), "value": path} for path in paths],
                                value=paths[0],
                                clearable=False,
                            ),
                        ],
                    ),
                    html.Div(
                        className="control",
                        children=[
                            html.Div("Field", className="control-label"),
                            dcc.Dropdown(
                                id="field",
                                options=available_field_options(first_case),
                                value=default_field_name(first_case),
                                clearable=False,
                            ),
                        ],
                    ),
                    html.Div(
                        className="control",
                        title=SLICE_TOOLTIP,
                        children=[
                            html.Div(
                                className="label-row",
                                children=[
                                    html.Div("Slice", className="control-label", title=SLICE_TOOLTIP),
                                    html.Span("?", className="help-dot", title=SLICE_TOOLTIP),
                                ],
                            ),
                            html.Div(
                                className="segmented",
                                title=SLICE_TOOLTIP,
                                children=[
                                    dcc.RadioItems(
                                        id="y-mode",
                                        options=[
                                            {"label": "Y mean", "value": "mean"},
                                            {"label": "South", "value": "south"},
                                            {"label": "North", "value": "north"},
                                        ],
                                        value=DEFAULT_Y_MODE,
                                        inline=True,
                                        inputStyle={"marginRight": "6px"},
                                    ),
                                ],
                            ),
                        ],
                    ),
                ],
            ),
            html.Div(
                className="control",
                style={"marginBottom": "14px"},
                children=[
                    html.Div("Overlays", className="control-label"),
                    dcc.Checklist(
                        id="overlays",
                        options=[
                            {"label": "Vertical velocity contours", "value": "w_contours"},
                            {"label": "Cloud outline", "value": "cloud_outline"},
                        ],
                        value=[],
                        inline=True,
                        inputStyle={"marginRight": "6px", "marginLeft": "10px"},
                    ),
                ],
            ),
            html.Div(
                className="slider-wrap",
                children=[
                    dcc.Slider(
                        id="time-index",
                        min=0,
                        max=len(time_labels) - 1,
                        step=1,
                        value=len(time_labels) - 1,
                        marks=slider_marks(time_labels),
                        tooltip={"placement": "bottom", "always_visible": False},
                    )
                ],
            ),
            html.Div(id="metrics", className="metrics"),
            html.Div(
                className="grid-main",
                children=[
                    html.Div(className="panel", children=[html.Div(id="cross-section")]),
                    html.Div(
                        className="side",
                        children=[
                            html.Div(className="panel", children=[dcc.Graph(id="surface-panel", config={"displaylogo": False})]),
                            html.Div(className="panel", children=[dcc.Graph(id="profile-panel", config={"displaylogo": False})]),
                        ],
                    ),
                ],
            ),
            html.Div(
                className="panel",
                style={"marginTop": "14px"},
                children=[dcc.Graph(id="hovmoller", config={"displaylogo": False})],
            ),
        ],
    )

    @app.callback(
        Output("field", "options"),
        Output("field", "value"),
        Output("time-index", "max"),
        Output("time-index", "marks"),
        Output("time-index", "value"),
        Output("active-path", "data"),
        Input("path", "value"),
        State("field", "value"),
        State("active-path", "data"),
        State("time-index", "value"),
    )
    def update_case_controls(path: str, requested_field: str | None, previous_path: str | None, previous_time_idx: int | None):
        return case_control_state(path, requested_field, previous_path, previous_time_idx)

    @app.callback(
        Output("metrics", "children"),
        Output("cross-section", "children"),
        Output("surface-panel", "figure"),
        Output("profile-panel", "figure"),
        Output("hovmoller", "figure"),
        Input("path", "value"),
        Input("field", "value"),
        Input("time-index", "value"),
        Input("y-mode", "value"),
        Input("overlays", "value"),
    )
    def update_figures(path: str, field_name: str, time_idx: int, y_mode: str, overlays: list[str]):
        case = read_case(path)
        field_name = select_field_for_case(case, field_name)
        labels = times(case)
        time_idx = max(0, min(int(time_idx), len(labels) - 1))
        y_mode = valid_y_mode(y_mode)
        overlays = overlays or []
        return (
            make_metrics(case, time_idx, y_mode),
            cross_section_panel(case, field_name, time_idx, y_mode, overlays),
            plot_surface(case, time_idx, y_mode),
            plot_profile(case, time_idx, y_mode),
            plot_hovmoller(case, field_name, y_mode),
        )

    return app


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--path", action="append", help="Specific wrfout file to show. Can be passed more than once.")
    parser.add_argument("--glob", default=DEFAULT_GLOB, help="Glob used when --path is not supplied.")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8061)
    args = parser.parse_args()

    paths = args.path if args.path else discover_paths(args.glob)
    app = build_app(paths)
    app.run(host=args.host, port=args.port, debug=False)


if __name__ == "__main__":
    main()
