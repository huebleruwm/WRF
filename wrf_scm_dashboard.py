#!/usr/bin/env python3
"""Dash viewer for cheap WRF SCM smoke-test output.

Run from the WRF repo root:

    python wrf_scm_dashboard.py

Then open:

    http://127.0.0.1:8050
"""

from __future__ import annotations

import argparse
from functools import lru_cache
from pathlib import Path
from typing import Iterable

import numpy as np
import plotly.graph_objects as go
import xarray as xr
from dash import Dash, Input, Output, State, dcc, html, no_update
from dash.exceptions import PreventUpdate
from plotly.subplots import make_subplots


DEFAULT_GLOB = "install_scm_baseline_gnu13_cpp/test/em_scm_xy*/wrfout_d01_*"
G = 9.80665

VERTICAL_DIMS = ("bottom_top", "bottom_top_stag", "soil_layers_stag")
Y_DIMS = ("south_north", "south_north_stag")
X_DIMS = ("west_east", "west_east_stag")

DERIVED_DESCRIPTIONS = {
    "THETA": ("Potential temperature", "T + 300", "K"),
    "PRESSURE": ("Full pressure", "P + PB", "Pa"),
    "HEIGHT_AGL": ("Height above ground", "(PH + PHB) / g, mass-level averaged when needed", "m"),
}

PREFERRED_VARIABLES = [
    "THETA",
    "QVAPOR",
    "QCLOUD",
    "PBLH",
    "QKE",
    "PRESSURE",
    "T",
    "T2",
    "HFX",
    "LH",
    "QFX",
    "UST",
    "U",
    "V",
    "W",
]

COLORWAY = [
    "#2f6f5e",
    "#b66a2c",
    "#4f6fb3",
    "#8a5f9e",
    "#48605b",
    "#b14d57",
]


def discover_default_paths() -> list[str]:
    return [str(path) for path in sorted(Path(".").glob(DEFAULT_GLOB)) if path.is_file()]


@lru_cache(maxsize=32)
def open_dataset(path: str) -> xr.Dataset:
    return xr.open_dataset(path)


def label_for_path(path: str) -> str:
    p = Path(path)
    parent = p.parent.name
    label = parent
    if parent == "em_scm_xy":
        label = "Default PBL"
    elif parent == "em_scm_xy_mynn":
        label = "MYNN PBL"

    try:
        pbl = open_dataset(path).attrs.get("BL_PBL_PHYSICS")
    except Exception:
        pbl = None

    if pbl is not None:
        label = f"{label} (bl_pbl_physics={pbl})"
    return label


def times_for_dataset(ds: xr.Dataset) -> list[str]:
    if "Times" not in ds:
        return [str(i) for i in range(int(ds.sizes.get("Time", 1)))]

    raw = ds["Times"].values
    times: list[str] = []
    for row in raw:
        chars: list[str] = []
        for item in row:
            if isinstance(item, bytes):
                chars.append(item.decode("utf-8"))
            else:
                chars.append(str(item))
        times.append("".join(chars).strip())
    return times


def numeric_variables(ds: xr.Dataset) -> set[str]:
    names: set[str] = set()
    for name, da in ds.data_vars.items():
        if np.issubdtype(da.dtype, np.number):
            names.add(name)
    if "T" in ds:
        names.add("THETA")
    if "P" in ds and "PB" in ds:
        names.add("PRESSURE")
    if "PH" in ds and "PHB" in ds:
        names.add("HEIGHT_AGL")
    return names


def variable_options(paths: Iterable[str]) -> list[dict[str, str]]:
    available: set[str] = set()
    for path in paths:
        try:
            available |= numeric_variables(open_dataset(path))
        except Exception:
            continue

    ordered = [name for name in PREFERRED_VARIABLES if name in available]
    ordered.extend(sorted(available - set(ordered)))
    return [{"label": variable_label(name, paths), "value": name} for name in ordered]


def variable_label(name: str, paths: Iterable[str] = ()) -> str:
    if name in DERIVED_DESCRIPTIONS:
        desc, _, units = DERIVED_DESCRIPTIONS[name]
        return f"{name} - {desc} ({units})"

    for path in paths:
        try:
            ds = open_dataset(path)
        except Exception:
            continue
        if name in ds:
            desc = ds[name].attrs.get("description", "").strip()
            units = ds[name].attrs.get("units", "").strip()
            if desc and units:
                return f"{name} - {desc} ({units})"
            if desc:
                return f"{name} - {desc}"
            if units:
                return f"{name} ({units})"
    return name


def get_var(ds: xr.Dataset, name: str) -> xr.DataArray | None:
    if name == "THETA" and "T" in ds:
        da = ds["T"] + 300.0
        da.attrs.update(description="Potential temperature", units="K")
        return da
    if name == "PRESSURE" and "P" in ds and "PB" in ds:
        da = ds["P"] + ds["PB"]
        da.attrs.update(description="Full pressure", units="Pa")
        return da
    if name == "HEIGHT_AGL" and "PH" in ds and "PHB" in ds:
        da = (ds["PH"] + ds["PHB"]) / G
        da = da - da.isel(bottom_top_stag=0)
        da.attrs.update(description="Height above ground", units="m")
        return da
    if name in ds:
        return ds[name]
    return None


def dim_size(ds: xr.Dataset, names: Iterable[str], default: int = 1) -> int:
    for name in names:
        if name in ds.sizes:
            return int(ds.sizes[name])
    return default


def first_present_dim(da: xr.DataArray, names: Iterable[str]) -> str | None:
    for name in names:
        if name in da.dims:
            return name
    return None


def clamp_idx(value: int | None, size: int) -> int:
    if value is None:
        return 0
    return max(0, min(int(value), max(size - 1, 0)))


def select_time_yx(
    da: xr.DataArray,
    ds: xr.Dataset,
    time_idx: int,
    i_idx: int,
    j_idx: int,
) -> xr.DataArray:
    indexers: dict[str, int] = {}
    if "Time" in da.dims:
        indexers["Time"] = clamp_idx(time_idx, int(ds.sizes["Time"]))
    for dim in Y_DIMS:
        if dim in da.dims:
            indexers[dim] = clamp_idx(j_idx, int(ds.sizes[dim]))
    for dim in X_DIMS:
        if dim in da.dims:
            indexers[dim] = clamp_idx(i_idx, int(ds.sizes[dim]))
    return da.isel(indexers)


def select_point(
    da: xr.DataArray,
    ds: xr.Dataset,
    time_idx: int | None = None,
    level_idx: int | None = None,
    i_idx: int = 0,
    j_idx: int = 0,
    keep_time: bool = False,
) -> xr.DataArray:
    indexers: dict[str, int] = {}
    if "Time" in da.dims and not keep_time and time_idx is not None:
        indexers["Time"] = clamp_idx(time_idx, int(ds.sizes["Time"]))
    for dim in VERTICAL_DIMS:
        if dim in da.dims and level_idx is not None:
            indexers[dim] = clamp_idx(level_idx, int(ds.sizes[dim]))
    for dim in Y_DIMS:
        if dim in da.dims:
            indexers[dim] = clamp_idx(j_idx, int(ds.sizes[dim]))
    for dim in X_DIMS:
        if dim in da.dims:
            indexers[dim] = clamp_idx(i_idx, int(ds.sizes[dim]))
    return da.isel(indexers)


def height_profile(
    ds: xr.Dataset,
    variable_da: xr.DataArray,
    time_idx: int,
    i_idx: int,
    j_idx: int,
) -> tuple[np.ndarray, str]:
    vertical_dim = first_present_dim(variable_da, VERTICAL_DIMS)
    if vertical_dim is None:
        return np.array([]), "none"

    if vertical_dim in ("bottom_top", "bottom_top_stag") and "PH" in ds and "PHB" in ds:
        z_stag = get_var(ds, "HEIGHT_AGL")
        assert z_stag is not None
        z_stag = select_time_yx(z_stag, ds, time_idx, i_idx, j_idx)
        z_values = np.asarray(z_stag.values, dtype=float)
        if vertical_dim == "bottom_top":
            z_values = 0.5 * (z_values[:-1] + z_values[1:])
        return z_values, "height AGL (m)"

    if vertical_dim == "soil_layers_stag" and "ZS" in ds:
        return np.asarray(ds["ZS"].isel(Time=0).values, dtype=float), "soil depth (m)"

    nlev = int(ds.sizes[vertical_dim])
    return np.arange(nlev, dtype=float), vertical_dim


def nice_number(value: object) -> str:
    if isinstance(value, (float, np.floating)):
        return f"{float(value):.4g}"
    return str(value)


def empty_figure(message: str) -> go.Figure:
    fig = go.Figure()
    fig.add_annotation(
        text=message,
        x=0.5,
        y=0.5,
        xref="paper",
        yref="paper",
        showarrow=False,
        font={"size": 15, "color": "#53625f"},
    )
    fig.update_layout(template="plotly_white", height=360, margin=dict(l=30, r=30, t=50, b=30))
    return fig


def style_figure(fig: go.Figure, title: str, height: int = 380) -> go.Figure:
    fig.update_layout(
        title={"text": title, "x": 0.02, "xanchor": "left", "font": {"size": 18}},
        template="plotly_white",
        colorway=COLORWAY,
        height=height,
        margin=dict(l=55, r=24, t=58, b=45),
        legend=dict(orientation="h", yanchor="bottom", y=1.02, xanchor="right", x=1),
        paper_bgcolor="white",
        plot_bgcolor="white",
        font=dict(family="Inter, Segoe UI, Arial, sans-serif", color="#24312f"),
    )
    fig.update_xaxes(showgrid=True, gridcolor="#e5ebe8", zeroline=False)
    fig.update_yaxes(showgrid=True, gridcolor="#e5ebe8", zeroline=False)
    return fig


def profile_figure(paths: list[str], variable: str, time_idx: int, i_idx: int, j_idx: int) -> go.Figure:
    fig = go.Figure()
    missing: list[str] = []
    plotted = 0
    units = ""
    y_label = "model level"

    for path in paths:
        ds = open_dataset(path)
        da = get_var(ds, variable)
        label = label_for_path(path)
        if da is None:
            missing.append(label)
            continue

        vertical_dim = first_present_dim(da, VERTICAL_DIMS)
        units = da.attrs.get("units", units)
        if vertical_dim is None:
            value = select_point(da, ds, time_idx=time_idx, i_idx=i_idx, j_idx=j_idx)
            fig.add_trace(go.Bar(x=[label], y=[float(np.asarray(value.values))], name=label))
            plotted += 1
            continue

        selected = select_time_yx(da, ds, time_idx, i_idx, j_idx)
        values = np.asarray(selected.values, dtype=float)
        vertical, y_label = height_profile(ds, da, time_idx, i_idx, j_idx)
        if values.ndim != 1 or vertical.size != values.size:
            missing.append(f"{label} (unsupported shape {values.shape})")
            continue
        fig.add_trace(go.Scatter(x=values, y=vertical, mode="lines+markers", name=label))
        plotted += 1

    if plotted == 0:
        return empty_figure(f"{variable} is not plottable for the selected runs.")

    x_title = variable if not units else f"{variable} ({units})"
    fig.update_xaxes(title=x_title)
    fig.update_yaxes(title=y_label)
    if y_label == "soil depth (m)":
        fig.update_yaxes(autorange="reversed")
    if missing:
        fig.add_annotation(
            text="Missing: " + ", ".join(missing[:3]),
            x=0.01,
            y=-0.22,
            xref="paper",
            yref="paper",
            showarrow=False,
            align="left",
            font={"size": 12, "color": "#7b4b2a"},
        )
    return style_figure(fig, "Selected-Time Profile Or Value", height=430)


def timeseries_figure(
    paths: list[str],
    variable: str,
    level_idx: int,
    i_idx: int,
    j_idx: int,
) -> go.Figure:
    fig = go.Figure()
    missing: list[str] = []
    units = ""
    plotted = 0

    for path in paths:
        ds = open_dataset(path)
        da = get_var(ds, variable)
        label = label_for_path(path)
        if da is None or "Time" not in da.dims:
            missing.append(label)
            continue

        vertical_dim = first_present_dim(da, VERTICAL_DIMS)
        selected = select_point(
            da,
            ds,
            level_idx=level_idx if vertical_dim else None,
            i_idx=i_idx,
            j_idx=j_idx,
            keep_time=True,
        )
        values = np.asarray(selected.values, dtype=float)
        times = times_for_dataset(ds)
        units = da.attrs.get("units", units)
        fig.add_trace(go.Scatter(x=times, y=values, mode="lines+markers", name=label))
        plotted += 1

    if plotted == 0:
        return empty_figure(f"{variable} has no time axis for the selected runs.")

    y_title = variable if not units else f"{variable} ({units})"
    fig.update_xaxes(title="WRF time")
    fig.update_yaxes(title=y_title)
    if missing:
        fig.add_annotation(
            text="Missing: " + ", ".join(missing[:3]),
            x=0.01,
            y=-0.22,
            xref="paper",
            yref="paper",
            showarrow=False,
            align="left",
            font={"size": 12, "color": "#7b4b2a"},
        )
    return style_figure(fig, "Point Time Series", height=350)


def field_figure(
    paths: list[str],
    variable: str,
    time_idx: int,
    level_idx: int,
) -> go.Figure:
    available: list[tuple[str, np.ndarray, str]] = []

    for path in paths[:4]:
        ds = open_dataset(path)
        da = get_var(ds, variable)
        if da is None:
            continue

        selected = da
        if "Time" in selected.dims:
            selected = selected.isel(Time=clamp_idx(time_idx, int(ds.sizes["Time"])))
        for dim in VERTICAL_DIMS:
            if dim in selected.dims:
                selected = selected.isel({dim: clamp_idx(level_idx, int(ds.sizes[dim]))})
        remaining_y = first_present_dim(selected, Y_DIMS)
        remaining_x = first_present_dim(selected, X_DIMS)
        if remaining_y is None or remaining_x is None:
            continue
        field = np.asarray(selected.values, dtype=float)
        if field.ndim != 2:
            continue
        available.append((label_for_path(path), field, da.attrs.get("units", "")))

    if not available:
        return empty_figure(f"{variable} does not have a horizontal field at this selection.")

    fig = make_subplots(
        rows=1,
        cols=len(available),
        subplot_titles=[item[0] for item in available],
        horizontal_spacing=0.08,
    )
    zmin = min(float(np.nanmin(field)) for _, field, _ in available)
    zmax = max(float(np.nanmax(field)) for _, field, _ in available)
    units = available[0][2]
    colorbar_title = variable if not units else f"{variable}<br>{units}"

    for col, (_, field, _) in enumerate(available, start=1):
        fig.add_trace(
            go.Heatmap(
                z=field,
                colorscale="Viridis",
                zmin=zmin,
                zmax=zmax,
                colorbar=dict(title=colorbar_title) if col == len(available) else None,
                showscale=col == len(available),
            ),
            row=1,
            col=col,
        )
        fig.update_xaxes(title="west_east", row=1, col=col)
        fig.update_yaxes(title="south_north" if col == 1 else "", row=1, col=col)

    return style_figure(fig, "Horizontal Field At Selected Time/Level", height=350)


def metadata_children(paths: list[str], variable: str) -> list:
    rows = []
    for path in paths:
        ds = open_dataset(path)
        da = get_var(ds, variable)
        attrs = da.attrs if da is not None else {}
        rows.append(
            html.Tr(
                [
                    html.Td(label_for_path(path)),
                    html.Td(str(Path(path))),
                    html.Td(str(dict(ds.sizes))),
                    html.Td("missing" if da is None else " x ".join(da.dims)),
                    html.Td(attrs.get("description", "")),
                    html.Td(attrs.get("units", "")),
                ]
            )
        )

    return [
        html.Table(
            [
                html.Thead(
                    html.Tr(
                        [
                            html.Th("Run"),
                            html.Th("File"),
                            html.Th("Dataset Dims"),
                            html.Th("Variable Dims"),
                            html.Th("Description"),
                            html.Th("Units"),
                        ]
                    )
                ),
                html.Tbody(rows),
            ],
            style=TABLE_STYLE,
        )
    ]


def summary_cards(paths: list[str], variable: str, time_idx: int, level_idx: int, i_idx: int, j_idx: int) -> list:
    if not paths:
        return [metric_card("No runs", "Add or select a wrfout file")]

    ds0 = open_dataset(paths[0])
    times = times_for_dataset(ds0)
    da = get_var(ds0, variable)
    pbl_values = []
    for path in paths:
        pbl = open_dataset(path).attrs.get("BL_PBL_PHYSICS", "unknown")
        pbl_values.append(str(pbl))

    dims = "missing" if da is None else " x ".join(da.dims)
    time_label = times[clamp_idx(time_idx, len(times))] if times else str(time_idx)

    return [
        metric_card("Runs", str(len(paths)), "selected"),
        metric_card("PBL Schemes", ", ".join(pbl_values), "BL_PBL_PHYSICS"),
        metric_card("Variable Dims", dims, variable),
        metric_card("Selection", f"t={time_label}, k={level_idx}, i={i_idx}, j={j_idx}", "point/profile"),
    ]


def metric_card(title: str, value: str, subtitle: str = ""):
    return html.Div(
        [
            html.Div(title, style={"fontSize": "12px", "textTransform": "uppercase", "letterSpacing": "0.04em", "color": "#687572"}),
            html.Div(value, style={"fontSize": "22px", "fontWeight": "700", "color": "#1f2b29", "marginTop": "4px"}),
            html.Div(subtitle, style={"fontSize": "12px", "color": "#687572", "marginTop": "3px"}),
        ],
        style=CARD_STYLE,
    )


CARD_STYLE = {
    "background": "white",
    "border": "1px solid #dde6e2",
    "borderRadius": "8px",
    "padding": "14px 16px",
    "boxShadow": "0 1px 3px rgba(29, 44, 39, 0.06)",
    "minHeight": "84px",
}

TABLE_STYLE = {
    "width": "100%",
    "borderCollapse": "collapse",
    "fontSize": "13px",
    "background": "white",
}

LABEL_STYLE = {
    "fontSize": "12px",
    "fontWeight": "700",
    "textTransform": "uppercase",
    "letterSpacing": "0.04em",
    "color": "#4b5c58",
    "marginBottom": "6px",
}

CONTROL_STYLE = {
    "marginBottom": "18px",
}


def control(label: str, child):
    return html.Div([html.Div(label, style=LABEL_STYLE), child], style=CONTROL_STYLE)


initial_paths = discover_default_paths()

app = Dash(__name__, title="WRF SCM Viewer", suppress_callback_exceptions=True)

app.layout = html.Div(
    [
        dcc.Store(id="paths-store", data=initial_paths),
        html.Div(
            [
                html.Div(
                    [
                        html.Div("WRF SCM Output Viewer", style={"fontSize": "28px", "fontWeight": "800", "color": "#17211f"}),
                        html.Div(
                            "Inspect cheap single-column WRF smoke-test output, compare default PBL against MYNN, and sanity-check profiles before CLUBB integration.",
                            style={"fontSize": "15px", "color": "#52615e", "marginTop": "6px", "maxWidth": "900px"},
                        ),
                    ]
                ),
            ],
            style={
                "padding": "26px 30px",
                "borderBottom": "1px solid #dce5df",
                "background": "linear-gradient(90deg, #f7faf8 0%, #eef5ef 55%, #f8f4ed 100%)",
            },
        ),
        html.Div(
            [
                html.Div(
                    [
                        html.Div("Controls", style={"fontSize": "20px", "fontWeight": "800", "marginBottom": "18px"}),
                        control("Runs", dcc.Dropdown(id="runs-dropdown", multi=True, clearable=False)),
                        control("Variable", dcc.Dropdown(id="variable-dropdown", clearable=False)),
                        control("Time", dcc.Dropdown(id="time-dropdown", clearable=False)),
                        control("Vertical Level", dcc.Slider(id="level-slider", min=0, max=1, step=1, value=0, tooltip={"placement": "bottom", "always_visible": False})),
                        control("Grid i", dcc.Slider(id="i-slider", min=0, max=1, step=1, value=0, tooltip={"placement": "bottom", "always_visible": False})),
                        control("Grid j", dcc.Slider(id="j-slider", min=0, max=1, step=1, value=0, tooltip={"placement": "bottom", "always_visible": False})),
                        html.Div("Add Another wrfout", style={"fontSize": "20px", "fontWeight": "800", "margin": "26px 0 12px"}),
                        dcc.Input(
                            id="path-input",
                            type="text",
                            placeholder="Path to wrfout_d01_*",
                            style={
                                "width": "100%",
                                "boxSizing": "border-box",
                                "border": "1px solid #cfdad5",
                                "borderRadius": "6px",
                                "padding": "10px 11px",
                                "fontSize": "13px",
                            },
                        ),
                        html.Button(
                            "Load file",
                            id="load-path-button",
                            n_clicks=0,
                            style={
                                "marginTop": "10px",
                                "width": "100%",
                                "border": "0",
                                "borderRadius": "6px",
                                "background": "#2f6f5e",
                                "color": "white",
                                "fontWeight": "700",
                                "padding": "10px 12px",
                                "cursor": "pointer",
                            },
                        ),
                        html.Div(id="status-text", style={"fontSize": "12px", "color": "#65736f", "marginTop": "10px"}),
                    ],
                    style={
                        "width": "330px",
                        "flex": "0 0 330px",
                        "background": "#f8fbf9",
                        "borderRight": "1px solid #dce5df",
                        "padding": "24px",
                        "boxSizing": "border-box",
                    },
                ),
                html.Div(
                    [
                        html.Div(id="summary-cards", style={"display": "grid", "gridTemplateColumns": "repeat(4, minmax(150px, 1fr))", "gap": "12px", "marginBottom": "16px"}),
                        html.Div(dcc.Graph(id="profile-graph", config={"displaylogo": False}), style=CARD_STYLE | {"padding": "4px"}),
                        html.Div(
                            [
                                html.Div(dcc.Graph(id="timeseries-graph", config={"displaylogo": False}), style=CARD_STYLE | {"padding": "4px"}),
                                html.Div(dcc.Graph(id="field-graph", config={"displaylogo": False}), style=CARD_STYLE | {"padding": "4px"}),
                            ],
                            style={"display": "grid", "gridTemplateColumns": "1fr 1fr", "gap": "16px", "marginTop": "16px"},
                        ),
                        html.Div(
                            [
                                html.Div("Metadata", style={"fontSize": "20px", "fontWeight": "800", "marginBottom": "12px"}),
                                html.Div(id="metadata-table"),
                            ],
                            style=CARD_STYLE | {"marginTop": "16px", "overflowX": "auto"},
                        ),
                    ],
                    style={"flex": "1", "padding": "24px", "minWidth": 0},
                ),
            ],
            style={"display": "flex", "minHeight": "calc(100vh - 95px)"},
        ),
    ],
    style={"background": "#eef3f0", "fontFamily": "Inter, Segoe UI, Arial, sans-serif"},
)


@app.callback(
    Output("paths-store", "data"),
    Output("status-text", "children"),
    Input("load-path-button", "n_clicks"),
    State("path-input", "value"),
    State("paths-store", "data"),
    prevent_initial_call=True,
)
def add_path(_: int, raw_path: str | None, current_paths: list[str] | None):
    if not raw_path:
        raise PreventUpdate

    current_paths = list(current_paths or [])
    path = Path(raw_path).expanduser()
    if not path.is_absolute():
        path = (Path.cwd() / path).resolve()

    if not path.exists():
        return current_paths, f"File does not exist: {path}"
    if not path.is_file():
        return current_paths, f"Not a file: {path}"

    try:
        ds = open_dataset(str(path))
        if "Time" not in ds.sizes:
            return current_paths, f"Opened {path.name}, but it does not look like a WRF output file with Time."
    except Exception as exc:
        return current_paths, f"Could not open file: {exc}"

    path_string = str(path)
    if path_string not in current_paths:
        current_paths.append(path_string)
    return current_paths, f"Loaded {path.name}"


@app.callback(
    Output("runs-dropdown", "options"),
    Output("runs-dropdown", "value"),
    Input("paths-store", "data"),
    State("runs-dropdown", "value"),
)
def update_runs(paths: list[str] | None, selected: list[str] | None):
    paths = list(paths or [])
    options = [{"label": label_for_path(path), "value": path} for path in paths]
    selected = [path for path in (selected or paths) if path in paths]
    return options, selected


@app.callback(
    Output("variable-dropdown", "options"),
    Output("variable-dropdown", "value"),
    Input("runs-dropdown", "value"),
    State("variable-dropdown", "value"),
)
def update_variables(paths: list[str] | None, current: str | None):
    paths = list(paths or [])
    options = variable_options(paths)
    values = [option["value"] for option in options]
    if current in values:
        value = current
    elif "THETA" in values:
        value = "THETA"
    elif values:
        value = values[0]
    else:
        value = None
    return options, value


@app.callback(
    Output("time-dropdown", "options"),
    Output("time-dropdown", "value"),
    Output("level-slider", "max"),
    Output("level-slider", "marks"),
    Output("level-slider", "value"),
    Output("i-slider", "max"),
    Output("i-slider", "marks"),
    Output("i-slider", "value"),
    Output("j-slider", "max"),
    Output("j-slider", "marks"),
    Output("j-slider", "value"),
    Input("runs-dropdown", "value"),
    Input("variable-dropdown", "value"),
    State("time-dropdown", "value"),
    State("level-slider", "value"),
    State("i-slider", "value"),
    State("j-slider", "value"),
)
def update_selection_controls(
    paths: list[str] | None,
    variable: str | None,
    current_time: int | None,
    current_level: int | None,
    current_i: int | None,
    current_j: int | None,
):
    paths = list(paths or [])
    if not paths:
        return [], None, 0, {}, 0, 0, {}, 0, 0, {}, 0

    ds = open_dataset(paths[0])
    times = times_for_dataset(ds)
    time_options = [{"label": f"{idx}: {stamp}", "value": idx} for idx, stamp in enumerate(times)]
    time_value = clamp_idx(current_time if current_time is not None else len(times) - 1, len(times))

    da = get_var(ds, variable or "")
    vertical_size = 1
    if da is not None:
        vdim = first_present_dim(da, VERTICAL_DIMS)
        if vdim:
            vertical_size = int(ds.sizes[vdim])

    level_max = max(vertical_size - 1, 0)
    level_value = clamp_idx(current_level, vertical_size)
    level_marks = {0: "0", level_max: str(level_max)} if level_max else {0: "0"}

    nx = dim_size(ds, ("west_east",), 1)
    ny = dim_size(ds, ("south_north",), 1)
    i_max = max(nx - 1, 0)
    j_max = max(ny - 1, 0)
    i_value = clamp_idx(current_i, nx)
    j_value = clamp_idx(current_j, ny)
    i_marks = {0: "0", i_max: str(i_max)} if i_max else {0: "0"}
    j_marks = {0: "0", j_max: str(j_max)} if j_max else {0: "0"}

    return (
        time_options,
        time_value,
        level_max,
        level_marks,
        level_value,
        i_max,
        i_marks,
        i_value,
        j_max,
        j_marks,
        j_value,
    )


@app.callback(
    Output("summary-cards", "children"),
    Output("profile-graph", "figure"),
    Output("timeseries-graph", "figure"),
    Output("field-graph", "figure"),
    Output("metadata-table", "children"),
    Input("runs-dropdown", "value"),
    Input("variable-dropdown", "value"),
    Input("time-dropdown", "value"),
    Input("level-slider", "value"),
    Input("i-slider", "value"),
    Input("j-slider", "value"),
)
def update_plots(
    paths: list[str] | None,
    variable: str | None,
    time_idx: int | None,
    level_idx: int | None,
    i_idx: int | None,
    j_idx: int | None,
):
    paths = list(paths or [])
    if not paths or not variable:
        empty = empty_figure("Select at least one run and one variable.")
        return [metric_card("No selection", "Choose a run")], empty, empty, empty, []

    time_idx = int(time_idx or 0)
    level_idx = int(level_idx or 0)
    i_idx = int(i_idx or 0)
    j_idx = int(j_idx or 0)

    return (
        summary_cards(paths, variable, time_idx, level_idx, i_idx, j_idx),
        profile_figure(paths, variable, time_idx, i_idx, j_idx),
        timeseries_figure(paths, variable, level_idx, i_idx, j_idx),
        field_figure(paths, variable, time_idx, level_idx),
        metadata_children(paths, variable),
    )


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="View WRF SCM wrfout files in a Dash app.")
    parser.add_argument("--host", default="127.0.0.1", help="Host interface for Dash.")
    parser.add_argument("--port", default=8060, type=int, help="Port for Dash.")
    parser.add_argument("--debug", action="store_true", help="Run Dash in debug mode.")
    return parser.parse_args()


if __name__ == "__main__":
    args = parse_args()
    app.run(host=args.host, port=args.port, debug=args.debug)
