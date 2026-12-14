//! rexinbox: a calm view of your Linear tickets and the Rex tabs working on them.
//! All data and actions come from `rexinbox-data` (see README.md); this binary only draws and dispatches.

use std::collections::HashSet;
use std::env;
use std::process::{Command, Stdio};
use std::path::PathBuf;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, Receiver, Sender};
use std::thread;
use std::time::{Duration, Instant};

use ratatui::crossterm::event::{
    self, DisableMouseCapture, EnableMouseCapture, Event, KeyCode, KeyEventKind, KeyModifiers, MouseButton,
    MouseEventKind,
};
use ratatui::crossterm::execute;
use ratatui::layout::{Constraint, Layout, Rect};
use ratatui::style::{Color, Modifier, Style};
use ratatui::text::{Line, Span};
use ratatui::widgets::{Block, Borders, Clear, Paragraph};
use ratatui::{DefaultTerminal, Frame};
use serde::Deserialize;
use unicode_width::UnicodeWidthChar;

#[derive(Deserialize, Default)]
struct Snapshot {
    summary: String,
    error: Option<String>,
    #[serde(default)]
    hint: String,
    views: Vec<View>,
}

#[derive(Deserialize)]
struct View {
    name: String,
    columns: Vec<(String, u16, u8)>,
    rows: Vec<DataRow>,
    #[serde(default)]
    chip_col: Option<usize>,
    #[serde(default)]
    flex_max: Option<u16>,
    #[serde(default)]
    bar_col: Option<usize>,
}

#[derive(Deserialize)]
struct DataRow {
    cells: Vec<Vec<(String, String)>>,
    action: Option<Action>,
    #[serde(default)]
    gap: bool,
    #[serde(default)]
    chips: Vec<(String, String)>,
    #[serde(default)]
    mark: Option<String>,
    #[serde(default)]
    pin: Option<String>,
    #[serde(default)]
    header: bool,
    #[serde(default)]
    group: Option<String>,
    #[serde(default)]
    hidden: bool,
    #[serde(default)]
    toggle: Option<String>,
    #[serde(default)]
    more: usize,
    #[serde(default)]
    dismiss: Option<String>,
    #[serde(default)]
    detail: Option<String>,
    #[serde(default)]
    reply: Option<String>,
    #[serde(default)]
    wrap: Option<String>,
    #[serde(default)]
    new: Option<String>,
    #[serde(default)]
    new_prompt: Option<String>,
    /// (value, scale max, marker): drawn as a bar filling the view's bar_col.
    #[serde(default)]
    bar: Option<(f64, f64, Option<f64>)>,
}

/// What the one-line prompt at the bottom is for.
#[derive(Clone, Copy, PartialEq, Debug)]
enum Ask {
    Answer,
    NewSession,
}

#[derive(Deserialize, Clone)]
struct Action {
    kind: String,
    args: Vec<String>,
}

enum Msg {
    Data(Result<Snapshot, String>),
    Note(String),
}

fn helper() -> String {
    env::var("REXINBOX_DATA").unwrap_or_else(|_| concat!(env!("CARGO_MANIFEST_DIR"), "/rexinbox-data").into())
}

fn run_helper(args: &[&str]) -> Result<String, String> {
    let out = Command::new(helper()).args(args).output().map_err(|e| format!("rexinbox-data: {e}"))?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout).into_owned())
    } else {
        let err = String::from_utf8_lossy(&out.stderr);
        let line = err.lines().last().unwrap_or("").to_string();
        let msg = String::from_utf8_lossy(&out.stdout).trim().to_string();
        Err(if msg.is_empty() { line } else { msg })
    }
}

fn cache_dir() -> PathBuf {
    env::var("XDG_CACHE_HOME").map(PathBuf::from)
        .unwrap_or_else(|_| PathBuf::from(env::var("HOME").unwrap_or_default()).join(".cache"))
        .join("rexinbox")
}

fn autosort_file() -> PathBuf {
    cache_dir().join("autosort")
}

const TITLE_DEFAULT: u16 = 48;
const TITLE_MIN: u16 = 20;
const TITLE_MAX: u16 = 90;
const TITLE_STEP: u16 = 4;

fn load_title_width(path: &std::path::Path) -> u16 {
    std::fs::read_to_string(path).ok().and_then(|v| v.trim().parse().ok())
        .map_or(TITLE_DEFAULT, |w: u16| w.clamp(TITLE_MIN, TITLE_MAX))
}

fn save_title_width(path: &std::path::Path, w: u16) {
    if let Some(dir) = path.parent() {
        let _ = std::fs::create_dir_all(dir);
    }
    let _ = std::fs::write(path, format!("{w}\n"));
}

/// REXINBOX_AUTOSORT wins, then the last toggle, then on.
fn autosort_initial() -> bool {
    if let Ok(v) = env::var("REXINBOX_AUTOSORT") {
        return !matches!(v.as_str(), "0" | "off" | "false" | "no");
    }
    std::fs::read_to_string(autosort_file()).map(|v| v.trim() != "off").unwrap_or(true)
}

fn save_autosort(on: bool) {
    let path = autosort_file();
    if let Some(dir) = path.parent() {
        let _ = std::fs::create_dir_all(dir);
    }
    let _ = std::fs::write(path, if on { "on\n" } else { "off\n" });
}

/// Refreshes on a timer, or at once when asked; `true` also forces a Linear fetch. With auto-sort on,
/// each refresh first moves ticket tabs into their status sessions, so the snapshot shows the result.
fn loader(tx: Sender<Msg>, ask: Receiver<bool>, autosort: Arc<AtomicBool>) {
    let every = Duration::from_secs(env::var("REXINBOX_REFRESH").ok().and_then(|v| v.parse().ok()).unwrap_or(30));
    let mut force = true;
    loop {
        if autosort.load(Ordering::Relaxed) {
            if let Ok(out) = run_helper(&["sort"]) {
                let moved = out.lines().filter(|l| l.starts_with("move ")).count();
                if moved > 0 {
                    let _ = tx.send(Msg::Note(format!("sorted {moved} tab{}", if moved == 1 { "" } else { "s" })));
                }
            }
        }
        let args: &[&str] = if force { &["json", "--linear"] } else { &["json"] };
        let snap = run_helper(args).and_then(|s| serde_json::from_str(&s).map_err(|e| format!("bad snapshot: {e}")));
        if tx.send(Msg::Data(snap)).is_err() {
            return;
        }
        force = match ask.recv_timeout(every) {
            Ok(f) => f,
            Err(mpsc::RecvTimeoutError::Timeout) => false,
            Err(mpsc::RecvTimeoutError::Disconnected) => return,
        };
    }
}

fn style(name: &str) -> Style {
    let s = Style::new();
    match name {
        "dim" => s.add_modifier(Modifier::DIM),
        "bold" => s.add_modifier(Modifier::BOLD),
        "green" => s.fg(Color::Green),
        "yellow" => s.fg(Color::Yellow),
        "magenta" => s.fg(Color::Magenta),
        "cyan" => s.fg(Color::Cyan),
        "red" => s.fg(Color::Red),
        "blue" => s.fg(Color::Blue),
        _ => s,
    }
}

/// Display width in terminal cells: wide glyphs and emoji count 2.
fn dw(text: &str) -> usize {
    text.chars().map(|c| c.width().unwrap_or(0)).sum()
}

/// Spans clipped to `width` display cells with an end ellipsis. Control characters become spaces first:
/// a tab measures 0 here but the terminal expands it, which would push the line past the pane.
fn clipped(spans: &[(String, String)], width: usize) -> Line<'static> {
    let mut out = Vec::new();
    let mut used = 0;
    for (text, st) in spans {
        let mut piece = String::new();
        for ch in text.chars().map(|c| if c.is_control() { ' ' } else { c }) {
            let w = ch.width().unwrap_or(0);
            if used + w > width {
                while used + 1 > width {
                    match piece.pop() {
                        Some(c) => used -= c.width().unwrap_or(0),
                        None => break,
                    }
                }
                piece.push('…');
                out.push(Span::styled(piece, style(st)));
                return Line::from(out);
            }
            used += w;
            piece.push(ch);
        }
        out.push(Span::styled(piece, style(st)));
    }
    Line::from(out)
}

fn truecolor() -> bool {
    env::var("COLORTERM").is_ok_and(|v| v.contains("truecolor") || v.contains("24bit"))
}

fn hex_color(hex: &str) -> Option<Color> {
    let h = hex.strip_prefix('#')?;
    if h.len() != 6 {
        return None;
    }
    let n = u32::from_str_radix(h, 16).ok()?;
    Some(Color::Rgb((n >> 16) as u8, (n >> 8) as u8, n as u8))
}

/// Display width of a row's label chips: ` name ` each, one cell apart.
fn chips_width(chips: &[(String, String)]) -> usize {
    chips.iter().map(|(n, _)| dw(n) + 2).sum::<usize>() + chips.len().saturating_sub(1)
}

/// Every label as a chip in its Linear colour (dim without truecolor). Never cut: the title gives way instead.
fn chips_line(chips: &[(String, String)]) -> Line<'static> {
    let tc = truecolor();
    let mut spans = Vec::new();
    for (k, (name, hex)) in chips.iter().enumerate() {
        if k > 0 {
            spans.push(Span::raw(" "));
        }
        let st = match hex_color(hex).filter(|_| tc) {
            Some(c) => Style::new().fg(c).bg(Color::Indexed(236)),
            None => style("dim").bg(Color::Indexed(236)),
        };
        spans.push(Span::styled(format!(" {name} "), st));
    }
    Line::from(spans)
}

/// What a screen line of the table area stands for, for selection, scrolling and mouse clicks.
#[derive(Clone, Copy)]
enum LineFor {
    Row(usize),
    Blank,
}

struct App {
    snap: Snapshot,
    view: usize,
    sel: Vec<usize>,
    offset: Vec<usize>,
    expanded: HashSet<String>,
    input: Option<(Ask, String, String)>,
    help: bool,
    title_w: u16,
    title_file: PathBuf,
    loaded: Option<Instant>,
    note: String,
    lines: Vec<(u16, LineFor)>,
    tabs_area: Vec<(Rect, usize)>,
    ask: Sender<bool>,
    tx: Sender<Msg>,
    autosort: Arc<AtomicBool>,
}

impl App {
    fn new(tx: Sender<Msg>, ask: Sender<bool>, autosort: Arc<AtomicBool>) -> Self {
        App {
            snap: Snapshot::default(),
            view: 0,
            sel: Vec::new(),
            offset: Vec::new(),
            expanded: HashSet::new(),
            input: None,
            help: false,
            title_w: load_title_width(&cache_dir().join("title_width")),
            title_file: cache_dir().join("title_width"),
            loaded: None,
            note: String::new(),
            lines: Vec::new(),
            tabs_area: Vec::new(),
            ask,
            tx,
            autosort,
        }
    }

    fn view(&self) -> Option<&View> {
        self.snap.views.get(self.view)
    }

    /// Indices of the rows shown in this view: collapsed rows stay out until their group is expanded.
    fn visible(&self) -> Vec<usize> {
        let Some(v) = self.view() else { return Vec::new() };
        (0..v.rows.len())
            .filter(|&i| {
                let r = &v.rows[i];
                !r.hidden || r.group.as_ref().is_some_and(|g| self.expanded.contains(g))
            })
            .collect()
    }

    fn selectable(r: &DataRow) -> bool {
        r.action.is_some() || r.toggle.is_some()
    }

    fn slot(&mut self) -> usize {
        while self.sel.len() <= self.view {
            self.sel.push(0);
            self.offset.push(0);
        }
        self.view
    }

    /// The selected row; a cursor resting on a header (as at start) moves to the next row that does something.
    fn selected_row(&mut self) -> Option<usize> {
        let v = self.slot();
        let vis = self.visible();
        let rows = &self.view()?.rows;
        let at = self.sel[v].min(vis.len().saturating_sub(1));
        let pos = (at..vis.len()).find(|&k| Self::selectable(&rows[vis[k]]))
            .or_else(|| (0..at).rev().find(|&k| Self::selectable(&rows[vis[k]])))?;
        self.sel[v] = pos;
        vis.get(pos).copied()
    }

    fn row(&self, i: usize) -> Option<&DataRow> {
        self.view().and_then(|v| v.rows.get(i))
    }

    fn step(&mut self, delta: isize) {
        let v = self.slot();
        let vis = self.visible();
        if vis.is_empty() {
            return;
        }
        let rows = &self.snap.views[self.view].rows;
        let mut i = self.sel[v].min(vis.len() - 1) as isize;
        let start = i;
        loop {
            let next = i + delta.signum();
            if next < 0 || next >= vis.len() as isize {
                break;
            }
            i = next;
            if Self::selectable(&rows[vis[i as usize]]) && (i - start).abs() >= delta.abs() {
                break;
            }
        }
        if Self::selectable(&rows[vis[i as usize]]) {
            self.sel[v] = i as usize;
        }
    }

    fn command(&mut self, args: Vec<String>, refresh: bool) {
        let (tx, ask) = (self.tx.clone(), self.ask.clone());
        thread::spawn(move || {
            let refs: Vec<&str> = args.iter().map(String::as_str).collect();
            let _ = tx.send(Msg::Note(run_helper(&refs).unwrap_or_else(|e| e)));
            if refresh {
                let _ = ask.send(false);
            }
        });
    }

    fn run_action(&mut self, act: Action) {
        self.note = if act.kind == "resume" { "resuming…".into() } else { String::new() };
        let refresh = act.kind != "focus";
        self.command(std::iter::once(act.kind).chain(act.args).collect(), refresh);
    }

    fn next_view(&mut self) {
        self.view = (self.view + 1) % self.snap.views.len().max(1);
    }

    fn activate(&mut self) {
        let Some(i) = self.selected_row() else { return };
        let Some(r) = self.row(i) else { return };
        if let Some(g) = r.toggle.clone() {
            if !self.expanded.remove(&g) {
                self.expanded.insert(g);
            }
            return;
        }
        if let Some(act) = r.action.clone() {
            self.run_action(act);
        }
    }

    fn row_command(&mut self, args: impl FnOnce(&DataRow) -> Option<Vec<String>>) {
        let Some(i) = self.selected_row() else { return };
        if let Some(a) = self.row(i).and_then(args) {
            self.command(a, true);
        }
    }

    fn click(&mut self, x: u16, y: u16) {
        if let Some((_, v)) = self.tabs_area.iter().find(|(r, _)| r.contains((x, y).into())) {
            self.view = *v;
            return;
        }
        let Some(&(_, what)) = self.lines.iter().find(|(ly, _)| *ly == y) else { return };
        match what {
            LineFor::Row(i) => {
                let v = self.slot();
                if let Some(pos) = self.visible().iter().position(|&r| r == i) {
                    self.sel[v] = pos;
                    self.activate();
                }
            }
            LineFor::Blank => {}
        }
    }
}

const FLEX_MIN: u16 = 14;
const FLEX_MAX: u16 = 42;
const GAP: u16 = 2;

fn draw(f: &mut Frame, app: &mut App) {
    let area = f.area().inner(ratatui::layout::Margin { horizontal: 1, vertical: 0 });
    let [top, tabs, _, body, foot] = Layout::vertical([
        Constraint::Length(1),
        Constraint::Length(1),
        Constraint::Length(1),
        Constraint::Fill(1),
        Constraint::Length(1),
    ])
    .areas(area);
    app.lines.clear();

    let mut head = vec![Span::styled("rexinbox", Style::new().add_modifier(Modifier::BOLD)), Span::raw("   ")];
    head.push(Span::styled(if app.loaded.is_none() { "loading…".into() } else { app.snap.summary.clone() }, style("dim")));
    if let Some(e) = &app.snap.error {
        head.push(Span::styled(format!("   {e}"), style("red")));
    }
    f.render_widget(Paragraph::new(Line::from(head)), top);

    app.tabs_area.clear();
    let mut x = tabs.x;
    let mut spans = Vec::new();
    for (i, v) in app.snap.views.iter().enumerate() {
        let label = format!(" {} ", v.name);
        let w = label.chars().count() as u16;
        app.tabs_area.push((Rect::new(x, tabs.y, w, 1), i));
        let st = if i == app.view { Style::new().add_modifier(Modifier::BOLD | Modifier::UNDERLINED) } else { style("dim") };
        spans.push(Span::styled(label, st));
        spans.push(Span::raw("  "));
        x += w + 2;
    }
    f.render_widget(Paragraph::new(Line::from(spans)), tabs);

    draw_rows(f, app, body);
    draw_footer(f, app, foot);
    if app.help {
        draw_help(f, app);
    }
}

/// `text` word-wrapped to `width` display cells, at most `max` lines; a cut last line ends in an ellipsis.
fn wrapped(text: &str, width: usize, max: usize) -> Vec<Line<'static>> {
    let mut lines: Vec<String> = vec![String::new()];
    for word in text.split_whitespace() {
        let cur = lines.last_mut().unwrap();
        if cur.is_empty() || dw(cur) + 1 + dw(word) <= width {
            if !cur.is_empty() {
                cur.push(' ');
            }
            cur.push_str(word);
        } else {
            lines.push(word.to_string());
        }
    }
    let cut = lines.len() > max || lines.iter().any(|l| dw(l) > width);
    lines.truncate(max);
    let n = lines.len();
    lines.into_iter().enumerate().map(|(k, l)| {
        let last = k + 1 == n && cut;
        let l = if last { format!("{l}{}", " ".repeat(width)) } else { l };
        let line = clipped(&[(l, String::new())], if last { width } else { width.max(1) });
        if last && !line.spans.iter().any(|s| s.content.ends_with('…')) {
            let mut text: String = line.spans.iter().map(|s| s.content.to_string()).collect();
            while dw(&text) + 1 > width { text.pop(); }
            return Line::from(format!("{}…", text.trim_end()));
        }
        line
    }).collect()
}

/// Each row's cells padded or cut to exactly their column's display width, so the next column always starts
/// at the same x whatever the cell holds (emoji, CJK, label chips).
fn render_cells(view: &View, r: &DataRow, cols: &[usize], widths: &[u16]) -> Vec<Line<'static>> {
    cols.iter().zip(widths).map(|(&c, &w)| {
        let cell = r.cells.get(c).map(Vec::as_slice).unwrap_or(&[]);
        let mut line = match (view.chip_col == Some(c), view.bar_col == Some(c), r.bar) {
            (true, _, _) => chips_line(&r.chips),
            (_, true, Some(bar)) => bar_line(bar, w as usize),
            _ => clipped(cell, w as usize),
        };
        let used: usize = line.spans.iter().map(|s| dw(&s.content)).sum();
        line.spans.push(Span::raw(" ".repeat((w as usize).saturating_sub(used))));
        line
    }).collect()
}

/// A horizontal bar `width` cells long at full scale, in eighth-cell steps, with the marker as a yellow
/// rule at its own value.
fn bar_line((value, max, marker): (f64, f64, Option<f64>), width: usize) -> Line<'static> {
    const PARTS: [char; 8] = [' ', '▏', '▎', '▍', '▌', '▋', '▊', '▉'];
    let scale = if max > 0.0 { width as f64 / max } else { 0.0 };
    let eighths = (value * scale * 8.0).round() as usize;
    let mut cells: Vec<char> = (0..width).map(|i| match eighths.saturating_sub(i * 8) {
        0 => ' ',
        n if n >= 8 => '█',
        n => PARTS[n],
    }).collect();
    let at = marker.map(|m| ((m * scale) as usize).min(width.saturating_sub(1)));
    if let Some(at) = at.filter(|_| width > 0) {
        cells[at] = '┃';
    }
    let mut spans = Vec::new();
    for (i, ch) in cells.into_iter().enumerate() {
        let st = if Some(i) == at { "yellow" } else { "blue" };
        spans.push(Span::styled(ch.to_string(), style(st)));
    }
    Line::from(spans)
}

/// The view's columns: one that is empty in every shown row is dropped, the rest fit the width. One
/// layout for the whole view keeps columns lined up across groups.
fn group_columns(view: &View, rows: &[usize], width: u16, title_w: u16) -> (Vec<usize>, Vec<u16>) {
    let used: Vec<usize> = (0..view.columns.len())
        .filter(|&c| rows.iter().any(|&r| {
            let row = &view.rows[r];
            (view.chip_col == Some(c) && !row.chips.is_empty())
                || (view.bar_col == Some(c) && row.bar.is_some())
                || row.cells.get(c).is_some_and(|cell| cell.iter().any(|(t, _)| !t.is_empty()))
        }))
        .collect();
    let mut cols: Vec<(String, u16, u8)> = used.iter().map(|&c| view.columns[c].clone()).collect();
    if let Some(t) = cols.iter().position(|c| c.0 == "Title") {
        cols[t].1 = title_w;
    }
    if let Some(cc) = view.chip_col {
        let need = rows.iter().map(|&r| chips_width(&view.rows[r].chips)).max().unwrap_or(0) as u16;
        if let (Some(k), true) = (used.iter().position(|&c| c == cc), need > 0) {
            cols[k].1 = need;
        }
    }
    let (shown, widths) = fit_columns(&cols, width, view.flex_max.unwrap_or(FLEX_MAX));
    (shown.into_iter().map(|i| used[i]).collect(), widths)
}

fn draw_rows(f: &mut Frame, app: &mut App, area: Rect) {
    let v = app.slot();
    let vis = app.visible();
    let selected = app.selected_row();
    let Some(view) = app.snap.views.get(app.view) else { return };
    if vis.is_empty() {
        f.render_widget(Paragraph::new(Span::styled("  nothing here yet", style("dim"))), area);
        return;
    }

    let mut out: Vec<(Line<'static>, LineFor)> = Vec::new();
    let mut cols: (Vec<usize>, Vec<u16>) = (Vec::new(), Vec::new());
    for (k, &i) in vis.iter().enumerate() {
        let r = &view.rows[i];
        if k == 0 {
            cols = group_columns(view, &vis, area.width, app.title_w);
        }
        if r.gap && !out.is_empty() {
            out.push((Line::default(), LineFor::Blank));
        }
        let line = if r.header {
            let spans: Vec<(String, String)> = r.cells.first().cloned().unwrap_or_default();
            clipped(&spans, area.width as usize)
        } else if let Some(g) = &r.toggle {
            let text = if app.expanded.contains(g) { "show less".to_string() } else { format!("+{} more", r.more) };
            clipped(&[(format!("    {text}"), "dim".into())], area.width as usize)
        } else {
            let mut spans: Vec<Span<'static>> = Vec::new();
            for (n, cell) in render_cells(view, r, &cols.0, &cols.1).into_iter().enumerate() {
                if n > 0 {
                    spans.push(Span::raw(" ".repeat(GAP as usize)));
                }
                spans.extend(cell.spans);
            }
            Line::from(spans)
        };
        let line = if selected == Some(i) {
            line.style(Style::new().bg(Color::Indexed(236)).add_modifier(Modifier::BOLD))
        } else {
            line
        };
        out.push((line, LineFor::Row(i)));
        if let Some(text) = &r.wrap {
            let indent = cols.1.first().map_or(0, |w| *w + GAP) as usize;
            for l in wrapped(text, (area.width as usize).saturating_sub(indent), 2) {
                let mut spans = vec![Span::raw(" ".repeat(indent))];
                spans.extend(l.spans);
                let l = Line::from(spans);
                out.push((if selected == Some(i) { l.style(Style::new().bg(Color::Indexed(236))) } else { l }, LineFor::Row(i)));
            }
        }
    }

    let height = area.height as usize;
    let sel_line = out.iter().position(|(_, w)| matches!(w, LineFor::Row(i) if Some(*i) == selected)).unwrap_or(0);
    let mut off = app.offset[v].min(out.len().saturating_sub(1));
    if sel_line < off {
        off = sel_line.saturating_sub(1);
    } else if sel_line >= off + height {
        off = sel_line + 1 - height;
    }
    app.offset[v] = off;
    let shown: Vec<Line> = out.iter().skip(off).take(height).map(|(l, _)| l.clone()).collect();
    for (n, (_, what)) in out.iter().skip(off).take(height).enumerate() {
        app.lines.push((area.y + n as u16, *what));
    }
    f.render_widget(Paragraph::new(shown), area);
}

fn draw_footer(f: &mut Frame, app: &mut App, area: Rect) {
    let line = if let Some((ask, id, text)) = &app.input {
        let (label, enter) = match ask {
            Ask::Answer => (format!("answer {id}: "), "   ⏎ type into main   esc cancel"),
            Ask::NewSession => (format!("new session {id}: "), "   ⏎ start it   esc cancel"),
        };
        // The prefilled instruction can be long: keep its end (where you type) and the key hints in view.
        let room = (area.width as usize).saturating_sub(dw(&label) + dw(enter) + 2);
        let chars: Vec<char> = text.chars().collect();
        let mut start = 0;
        while start < chars.len() && dw(&chars[start..].iter().collect::<String>()) > room {
            start += 1;
        }
        let shown: String = chars[start..].iter().collect();
        Line::from(vec![
            Span::styled(label, style("yellow")),
            Span::raw(format!("{}{shown}▏", if start > 0 { "…" } else { "" })),
            Span::styled(enter, style("dim")),
        ])
    } else {
        let mut spans = vec![Span::styled("? help", style("dim"))];
        if !app.note.is_empty() {
            spans.push(Span::styled(format!("   {}", app.note), style("yellow")));
        }
        Line::from(spans)
    };
    f.render_widget(Paragraph::new(line), area);
}

/// The `?` overlay: the selected row in full (its whole Stage text included), then keys and the glyph legend.
fn draw_help(f: &mut Frame, app: &mut App) {
    let selected = app.selected_row().and_then(|i| app.row(i)).and_then(|r| r.detail.clone());
    let sort = if app.autosort.load(Ordering::Relaxed) { "on" } else { "off" };
    let bold = Style::new().add_modifier(Modifier::BOLD);
    let mut lines = vec![Line::from(Span::styled("Selected", bold))];
    lines.push(Line::from(selected.unwrap_or_else(|| "nothing selected".into())));
    lines.push(Line::default());
    lines.push(Line::from(Span::styled("Keys", bold)));
    for k in ["↑↓ jk   move            ⏎   open: focus the tab, resume, expand +N more",
              "tab     next view (Tickets, Sessions, Needs you, Throughput)   a   answer the selected question",
              "n       new session for the selected ticket (edit the one-line instruction, ⏎ to start)",
              "p       ▲ priority      P   pin the ticket's project    x   dismiss a closed row",
              "[ ]     title narrower / wider (saved)",
              "r       refresh         s   auto-sort (now SORT)         q   quit      ?/esc  close"] {
        lines.push(Line::from(Span::styled(k.replace("SORT", sort), style("dim"))));
    }
    lines.push(Line::default());
    lines.push(Line::from(Span::styled("Legend", bold)));
    for k in ["● live tab   ↻ resumable   ⌀ no ticket   ● N open questions",
              "PR  ✓ ✗ ◌ CI   3c unresolved comments   ✓ ✗ … review   ⊛ sequester-approved",
              "Needs you  inbox (inbox.md) · rexorch (rexorch ask) · demo (ready to approve) · picker (a tab asking now: ⏎ jumps there)",
              "Throughput  ┃ 4-week avg · /t per ticket done · cw/cr cache write/read · ≥ partial week · no data before transcripts"] {
        lines.push(Line::from(Span::styled(k, style("dim"))));
    }
    if !app.snap.hint.is_empty() {
        lines.push(Line::default());
        lines.push(Line::from(Span::styled(app.snap.hint.clone(), style("dim"))));
    }
    if let Some(t) = app.loaded {
        lines.push(Line::from(Span::styled(format!("updated {}s ago", t.elapsed().as_secs()), style("dim"))));
    }
    let area = f.area();
    let w = area.width.saturating_sub(4).min(92);
    let h = (lines.len() as u16 + 2).min(area.height.saturating_sub(2));
    let rect = Rect::new(area.x + (area.width - w) / 2, area.y + (area.height.saturating_sub(h)) / 2, w, h);
    f.render_widget(Clear, rect);
    f.render_widget(
        Paragraph::new(lines).wrap(ratatui::widgets::Wrap { trim: false })
            .block(Block::default().borders(Borders::ALL).border_style(style("dim")).title(" rexinbox ")),
        rect,
    );
}

fn run(term: &mut DefaultTerminal) -> std::io::Result<()> {
    let (tx, rx) = mpsc::channel();
    let (ask, asked) = mpsc::channel();
    let autosort = Arc::new(AtomicBool::new(autosort_initial()));
    {
        let (tx, autosort) = (tx.clone(), autosort.clone());
        thread::spawn(move || loader(tx, asked, autosort));
    }
    let mut app = App::new(tx, ask, autosort);
    loop {
        while let Ok(msg) = rx.try_recv() {
            match msg {
                Msg::Data(Ok(s)) => {
                    app.snap = s;
                    app.loaded = Some(Instant::now());
                }
                Msg::Data(Err(e)) => app.note = e,
                Msg::Note(n) => app.note = n,
            }
        }
        term.draw(|f| draw(f, &mut app))?;
        if !event::poll(Duration::from_millis(250))? {
            continue;
        }
        match event::read()? {
            Event::Key(k) if k.kind == KeyEventKind::Press => {
                if app.on_key(k.code, k.modifiers) {
                    return Ok(());
                }
            }
            Event::Mouse(m) => match m.kind {
                MouseEventKind::Down(MouseButton::Left) => app.click(m.column, m.row),
                MouseEventKind::ScrollDown => app.step(1),
                MouseEventKind::ScrollUp => app.step(-1),
                _ => {}
            },
            _ => {}
        }
    }
}

impl App {
    /// One key press; true means quit. The help overlay and the answer prompt take keys first.
    fn on_key(&mut self, code: KeyCode, mods: KeyModifiers) -> bool {
        if self.help {
            if matches!(code, KeyCode::Esc | KeyCode::Char('?') | KeyCode::Char('q')) {
                self.help = false;
            }
            return false;
        }
        if let Some((ask, id, text)) = &mut self.input {
            match code {
                KeyCode::Esc => self.input = None,
                KeyCode::Enter => {
                    let args = match ask {
                        Ask::Answer => vec!["reply".into(), id.clone(), text.clone()],
                        Ask::NewSession => vec!["new".into(), id.clone(), "--prompt".into(), text.clone()],
                    };
                    if *ask == Ask::NewSession {
                        self.note = format!("starting a new session for {id}…");
                    }
                    let refresh = *ask == Ask::NewSession;
                    self.input = None;
                    self.command(args, refresh);
                }
                KeyCode::Backspace => {
                    text.pop();
                }
                KeyCode::Char(c) => text.push(c),
                _ => {}
            }
            return false;
        }
        match code {
            KeyCode::Char('q') | KeyCode::Esc => return true,
            KeyCode::Char('c') if mods.contains(KeyModifiers::CONTROL) => return true,
            KeyCode::Char('?') => self.help = true,
            KeyCode::Char('[') | KeyCode::Char(']') => {
                let w = if code == KeyCode::Char('[') { self.title_w.saturating_sub(TITLE_STEP) } else { self.title_w + TITLE_STEP };
                self.title_w = w.clamp(TITLE_MIN, TITLE_MAX);
                save_title_width(&self.title_file, self.title_w);
                self.note = format!("title width {}", self.title_w);
            }
            KeyCode::Tab | KeyCode::BackTab => self.next_view(),
            KeyCode::Char('s') => {
                let on = !self.autosort.load(Ordering::Relaxed);
                self.autosort.store(on, Ordering::Relaxed);
                save_autosort(on);
                self.note = format!("auto-sort {}", if on { "on" } else { "off" });
                if on {
                    let _ = self.ask.send(false);
                }
            }
            KeyCode::Char('r') => {
                self.note = "refreshing…".into();
                let _ = self.ask.send(true);
            }
            KeyCode::Char('a') => {
                if let Some(id) = self.selected_row().and_then(|i| self.row(i)).and_then(|r| r.reply.clone()) {
                    self.input = Some((Ask::Answer, id, String::new()));
                }
            }
            KeyCode::Char('n') => {
                let row = self.selected_row().and_then(|i| self.row(i));
                if let Some((id, text)) = row.and_then(|r| Some((r.new.clone()?, r.new_prompt.clone().unwrap_or_default()))) {
                    self.input = Some((Ask::NewSession, id, text));
                }
            }
            KeyCode::Char('p') => self.row_command(|r| r.mark.clone().map(|m| vec!["priority".into(), "toggle".into(), m])),
            KeyCode::Char('P') => self.row_command(|r| r.pin.clone().map(|t| vec!["pin".into(), t])),
            KeyCode::Char('x') => self.row_command(|r| r.dismiss.clone().map(|s| vec!["dismiss".into(), s])),
            KeyCode::Down | KeyCode::Char('j') => self.step(1),
            KeyCode::Up | KeyCode::Char('k') => self.step(-1),
            KeyCode::PageDown => self.step(10),
            KeyCode::PageUp => self.step(-10),
            KeyCode::Enter => self.activate(),
            _ => {}
        }
        false
    }
}

/// Drop the highest-priority columns until the rest fit; width-0 columns share what is left.
fn fit_columns(cols: &[(String, u16, u8)], width: u16, flex_max: u16) -> (Vec<usize>, Vec<u16>) {
    let max = cols.iter().map(|c| c.2).max().unwrap_or(0);
    for limit in (0..=max).rev() {
        let shown: Vec<usize> = (0..cols.len()).filter(|&i| cols[i].2 <= limit).collect();
        let flex = shown.iter().filter(|&&i| cols[i].1 == 0).count() as u16;
        let fixed: u16 = shown.iter().map(|&i| cols[i].1).sum::<u16>() + (shown.len() as u16).saturating_sub(1) * GAP;
        if fixed + flex * FLEX_MIN <= width || limit == 0 {
            let fill = if flex > 0 { (width.saturating_sub(fixed) / flex).min(flex_max) } else { 0 };
            let widths = shown.iter().map(|&i| if cols[i].1 == 0 { fill.max(4) } else { cols[i].1 }).collect();
            return (shown, widths);
        }
    }
    (Vec::new(), Vec::new())
}

fn main() -> std::io::Result<()> {
    let args: Vec<String> = env::args().skip(1).collect();
    if args.first().is_some_and(|a| ["priority", "throughput", "cost", "needs"].contains(&a.as_str())) {
        let status = Command::new(helper()).args(&args).status()?;
        std::process::exit(status.code().unwrap_or(1));
    }
    if args.first().is_some_and(|a| a == "-h" || a == "--help") {
        println!("rexinbox: Linear tickets and the Rex tabs working on them. Keys: ↑↓ ⏎ a n p P x tab r s q. See README.md.\n\n\
                  rexinbox                                  the TUI\n\
                  rexinbox priority add|rm|ls <TICKET|window id|here>   mark ▲ Priority and move that tab now\n\
                  rexinbox throughput [--weeks N] [--json]  tickets done, Claude tokens and cost per week\n\
                  rexinbox cost [--by ticket|item|week] [--json] [--full]   what each ticket, work item or week cost\n\
                  rexinbox needs [--json]                   everything waiting on you");
        return Ok(());
    }
    if env::var("REX_BLOCK").is_ok_and(|b| !b.is_empty()) {
        let _ = Command::new("rex").args(["block", "rename", "rexinbox"])
            .stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn();
    }
    let mut term = ratatui::init();
    execute!(std::io::stdout(), EnableMouseCapture)?;
    let res = run(&mut term);
    let _ = execute!(std::io::stdout(), DisableMouseCapture);
    ratatui::restore();
    res
}

#[cfg(test)]
mod tests {
    use super::fit_columns;

    fn cols() -> Vec<(String, u16, u8)> {
        [("a", 10, 0), ("flex", 0, 0), ("b", 20, 1), ("c", 30, 2)].iter().map(|(n, w, p)| (n.to_string(), *w, *p)).collect()
    }

    #[test]
    fn wide_shows_everything_and_flex_takes_the_rest_up_to_its_cap() {
        let (shown, widths) = fit_columns(&cols(), 200, super::FLEX_MAX);
        assert_eq!(shown, vec![0, 1, 2, 3]);
        assert_eq!(widths[1], super::FLEX_MAX);
        assert_eq!(fit_columns(&cols(), 90, super::FLEX_MAX).1[1], 90 - (10 + 20 + 30) - 3 * 2);
    }

    fn row(title: &str, chips: &[(&str, &str)]) -> super::DataRow {
        serde_json::from_value(serde_json::json!({
            "cells": [[["NES-1", "bold"]], [[title, ""]], [["#5710", ""]]],
            "action": null,
            "chips": chips.iter().map(|(n, c)| [n, c]).collect::<Vec<_>>(),
        })).unwrap()
    }

    #[test]
    fn every_cell_is_exactly_its_column_wide_so_the_next_column_lines_up() {
        let view: super::View = serde_json::from_value(serde_json::json!({
            "name": "Tickets", "rows": [],
            "columns": [["Ticket", 9, 0], ["Title", 20, 0], ["PR", 8, 0]],
        })).unwrap();
        for r in [row("plain ascii title that is long", &[]), row("🚀 emoji 👍 and 漢字 wide", &[]), row("tab\there", &[])] {
            let cells = super::render_cells(&view, &r, &[0, 1, 2], &[9, 20, 8]);
            let widths: Vec<usize> = cells.iter().map(|l| l.spans.iter().map(|s| super::dw(&s.content)).sum()).collect();
            assert_eq!(widths, vec![9, 20, 8], "{:?}", cells);
        }
    }

    #[test]
    fn bars_fill_their_column_to_scale_with_the_average_marker_inside() {
        let text = |l: super::Line| l.spans.iter().map(|s| s.content.to_string()).collect::<String>();
        assert_eq!(text(super::bar_line((10.0, 10.0, None), 8)), "████████");
        assert_eq!(text(super::bar_line((5.0, 10.0, Some(2.5)), 8)), "██┃█    ");
        assert_eq!(text(super::bar_line((0.0, 10.0, Some(10.0)), 4)), "   ┃");
        assert_eq!(text(super::bar_line((1.0, 16.0, None), 8)), "▌       ");
        assert_eq!(super::dw(&text(super::bar_line((3.0, 7.0, Some(6.9)), 13))), 13);
    }

    #[test]
    fn long_titles_and_needs_text_end_in_an_ellipsis_within_the_width() {
        let t = super::clipped(&[("Nest in your Wallet: Wallet card, passkey sign-in".into(), String::new())], 16);
        let text: String = t.spans.iter().map(|s| s.content.to_string()).collect();
        assert!(text.ends_with('…') && super::dw(&text) <= 16, "{text}");
        let line = super::clipped(&[("File 4 tickets?\td) ⚠ PostHog $current_url carries typed patient search text".into(),
                                      String::new())], 30);
        let text: String = line.spans.iter().map(|s| s.content.to_string()).collect();
        assert!(text.ends_with('…') && super::dw(&text) <= 30 && !text.contains('\t'), "{text}");
    }

    fn app(views: serde_json::Value) -> super::App {
        let (tx, _rx) = std::sync::mpsc::channel();
        let (ask, _asked) = std::sync::mpsc::channel();
        let mut app = super::App::new(tx, ask, std::sync::Arc::new(std::sync::atomic::AtomicBool::new(false)));
        app.title_w = super::TITLE_DEFAULT;
        app.title_file = std::env::temp_dir().join("rxi-test-title-width-unused");
        app.snap = serde_json::from_value(serde_json::json!({"summary": "s", "error": null, "views": views})).unwrap();
        app
    }

    fn screen(app: &mut super::App, w: u16, h: u16) -> Vec<String> {
        let mut term = ratatui::Terminal::new(ratatui::backend::TestBackend::new(w, h)).unwrap();
        term.draw(|f| super::draw(f, app)).unwrap();
        let buf = term.backend().buffer().clone();
        (0..h).map(|y| (0..w).map(|x| buf[(x, y)].symbol().to_string()).collect::<String>()).collect()
    }

    fn three_views() -> serde_json::Value {
        serde_json::json!([
            {"name": "Tickets", "chip_col": 2, "columns": [["Ticket", 9, 0], ["Title", 20, 0], ["Labels", 18, 0], ["PR", 8, 0]],
             "rows": [{"cells": [[["NES-1", ""]], [["A long title that will not fit", ""]], [], [["#5710", ""]]],
                       "chips": [["2.57.0", "#f2994a"], ["JORDAN", "#4cb782"]], "action": {"kind": "focus", "args": []},
                       "detail": "NES-1 · In Review · review R13 not ready, building again after the rebase"},
                      {"cells": [[["NES-2", ""]], [["Plain", ""]], [], [["#1", ""]]],
                       "chips": [["2.57.0", ""], ["EMILIE", ""], ["BLOCKING", ""], ["REGRESSION", ""]], "action": {"kind": "focus", "args": []}},
                      {"cells": [[["NES-3", ""]], [["No labels", ""]], [], [["#2", ""]]], "action": {"kind": "focus", "args": []}}]},
            {"name": "Sessions", "columns": [["Session", 3, 0], ["Tab", 20, 0]], "rows": []},
            {"name": "Needs you (2)", "flex_max": 1000, "columns": [["Item", 10, 0], ["Question", 0, 0]],
             "rows": [{"cells": [[["In Review", "bold"]]], "header": true, "action": null},
                      {"cells": [[["ir-1", ""]], [["Merge it?", ""]]], "reply": "ir-1", "action": {"kind": "focus", "args": []}},
                      {"cells": [[["No ticket", "bold"]]], "header": true, "action": null, "gap": true},
                      {"cells": [[["nt-1", ""]], [["Which seed?", ""]]], "reply": "nt-1", "action": {"kind": "focus", "args": []}}]}
        ])
    }

    #[test]
    fn labels_always_show_in_full_the_title_ellipsizes_and_columns_line_up() {
        let mut a = app(three_views());
        a.title_w = 20;
        let s = screen(&mut a, 120, 20);
        let rows: Vec<&String> = s.iter().filter(|l| l.contains("NES-")).collect();
        assert!(rows[0].contains("2.57.0") && rows[0].contains("JORDAN") && rows[0].contains("…"), "{}", rows[0]);
        for label in ["2.57.0", "EMILIE", "BLOCKING", "REGRESSION"] {
            assert!(rows[1].contains(label), "{label} missing: {}", rows[1]);
        }
        assert!(!s.iter().any(|l| l.contains(" +")), "no +N anywhere");
        let pr_x: Vec<usize> = rows.iter().map(|l| l.chars().position(|c| c == '#').unwrap()).collect();
        assert!(pr_x.iter().all(|&x| x == pr_x[0]), "PR column at {:?}", pr_x);
    }

    #[test]
    fn brackets_resize_the_title_within_bounds_and_the_width_persists() {
        let dir = std::env::temp_dir().join(format!("rxi-tw-{}", std::process::id()));
        let mut a = app(three_views());
        a.title_file = dir.join("title_width");
        a.title_w = super::TITLE_DEFAULT;
        a.on_key(super::KeyCode::Char(']'), super::KeyModifiers::NONE);
        assert_eq!(a.title_w, super::TITLE_DEFAULT + super::TITLE_STEP);
        assert_eq!(super::load_title_width(&a.title_file), a.title_w, "saved and reloaded");
        for _ in 0..40 {
            a.on_key(super::KeyCode::Char('['), super::KeyModifiers::NONE);
        }
        assert_eq!(a.title_w, super::TITLE_MIN);
        for _ in 0..40 {
            a.on_key(super::KeyCode::Char(']'), super::KeyModifiers::NONE);
        }
        assert_eq!(a.title_w, super::TITLE_MAX);
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn columns_after_the_title_line_up_and_labels_stay_whole_at_any_title_width() {
        for w in [super::TITLE_MIN, 70] {
            let mut a = app(three_views());
            a.title_w = w;
            let s = screen(&mut a, 160, 20);
            let rows: Vec<&String> = s.iter().filter(|l| l.contains("NES-")).collect();
            let pr_x: Vec<usize> = rows.iter().map(|l| l.chars().position(|c| c == '#').unwrap()).collect();
            assert!(pr_x.iter().all(|&x| x == pr_x[0]), "title {w}: PR at {pr_x:?}");
            for label in ["2.57.0", "EMILIE", "BLOCKING", "REGRESSION"] {
                assert!(rows[1].contains(label), "title {w}: {label} cut: {}", rows[1]);
            }
        }
    }

    #[test]
    fn n_prefills_the_new_session_instruction_and_help_lists_it() {
        let mut views = three_views();
        views[0]["rows"][0]["new"] = serde_json::json!("NES-1");
        views[0]["rows"][0]["new_prompt"] = serde_json::json!("Check NES-1 (A long title), PR #5710: PR state, comments and CI.");
        let mut a = app(views);
        a.on_key(super::KeyCode::Char('n'), super::KeyModifiers::NONE);
        let (ask, id, text) = a.input.clone().expect("n opens the prompt");
        assert_eq!((ask, id.as_str()), (super::Ask::NewSession, "NES-1"));
        assert!(text.starts_with("Check NES-1"));
        let bottom = screen(&mut a, 80, 20).pop().unwrap();
        assert!(bottom.contains("new session NES-1:") && bottom.contains("⏎ start it") && super::dw(bottom.trim_end()) <= 80, "{bottom}");
        a.on_key(super::KeyCode::Esc, super::KeyModifiers::NONE);
        assert!(a.input.is_none());
        a.on_key(super::KeyCode::Char('?'), super::KeyModifiers::NONE);
        assert!(screen(&mut a, 100, 24).join("\n").contains("new session for the selected ticket"));
    }

    #[test]
    fn tab_cycles_three_views_and_tickets_has_no_needs_block() {
        let mut a = app(three_views());
        let s = screen(&mut a, 100, 20);
        assert!(s[1].contains("Tickets") && s[1].contains("Sessions") && s[1].contains("Needs you (2)"));
        assert!(!s[2..].iter().any(|l| l.contains("Needs you")), "Tickets shows no Needs-you block");
        let mut seen = vec![a.view];
        for _ in 0..3 {
            a.on_key(super::KeyCode::Tab, super::KeyModifiers::NONE);
            seen.push(a.view);
        }
        assert_eq!(seen, vec![0, 1, 2, 0]);
    }

    #[test]
    fn bottom_is_one_line_and_question_mark_toggles_help_with_the_full_stage() {
        let mut a = app(three_views());
        let s = screen(&mut a, 100, 20);
        assert!(s[19].trim_start().starts_with("? help") && !s[18].contains("move") && !s[18].contains("legend"));
        a.on_key(super::KeyCode::Char('?'), super::KeyModifiers::NONE);
        let s = screen(&mut a, 100, 20).join("\n");
        assert!(s.contains("Selected") && s.contains("review R13 not ready, building again after the rebase"), "{s}");
        a.on_key(super::KeyCode::Esc, super::KeyModifiers::NONE);
        assert!(!a.help && !screen(&mut a, 100, 20).join("\n").contains("Selected"));
        a.on_key(super::KeyCode::Char('?'), super::KeyModifiers::NONE);
        a.on_key(super::KeyCode::Char('?'), super::KeyModifiers::NONE);
        assert!(!a.help);
    }

    #[test]
    fn needs_view_groups_by_session_and_a_answers_the_selected_item() {
        let mut a = app(three_views());
        a.view = 2;
        let s = screen(&mut a, 60, 20);
        let at = |t: &str| s.iter().position(|l| l.contains(t)).unwrap();
        assert!(at("In Review") < at("ir-1") && at("ir-1") < at("No ticket") && at("No ticket") < at("nt-1"));
        a.on_key(super::KeyCode::Char('a'), super::KeyModifiers::NONE);
        assert_eq!(a.input.as_ref().map(|(_, id, _)| id.as_str()), Some("ir-1"));
    }

    #[test]
    fn needs_questions_wrap_to_two_lines_and_end_in_an_ellipsis() {
        let text = "review round 13, finding 3: widgets saved without the table-shows setting now show and export Patients only, keep it or default to both";
        let lines = super::wrapped(text, 30, 2);
        let s: Vec<String> = lines.iter().map(|l| l.spans.iter().map(|x| x.content.to_string()).collect()).collect();
        assert_eq!(s.len(), 2);
        assert!(s.iter().all(|l| super::dw(l) <= 30), "{s:?}");
        assert!(s[1].ends_with('…'), "{s:?}");
        let short = super::wrapped("Merge it?", 30, 2);
        assert_eq!(short.len(), 1);
        assert!(!short[0].spans.iter().any(|x| x.content.contains('…')));
    }

    #[test]
    fn narrow_drops_highest_priority_first() {
        assert_eq!(fit_columns(&cols(), 60, super::FLEX_MAX).0, vec![0, 1, 2]);
        assert_eq!(fit_columns(&cols(), 30, super::FLEX_MAX).0, vec![0, 1]);
    }
}
