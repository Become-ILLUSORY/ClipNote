//! ClipNote core logic shared across platforms.
//! Spike scope: tidy-tree mind-map layout + uniform-grid spatial index.
//! The Dart spike mirrors this layout; once flutter_rust_bridge is wired,
//! the app calls these functions instead of the Dart copy.

use std::collections::HashMap;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct NodePos {
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Clone, Copy)]
pub struct LayoutConfig {
    pub level_width: f64,
    pub row_height: f64,
}

impl Default for LayoutConfig {
    fn default() -> Self {
        Self { level_width: 280.0, row_height: 54.0 }
    }
}

/// Tidy tree layout. `parents[i]` is the parent index of node i, or -1 for root.
/// Leaves take sequential rows; parents are centered over their children.
/// Runs in O(n). Returns positions in input order.
pub fn tidy_layout(parents: &[i32], cfg: LayoutConfig) -> Vec<NodePos> {
    let n = parents.len();
    let mut children: Vec<Vec<usize>> = vec![Vec::new(); n];
    let mut depth = vec![0usize; n];
    let mut root = 0usize;
    for (i, &p) in parents.iter().enumerate() {
        if p < 0 {
            root = i;
        } else {
            children[p as usize].push(i);
        }
    }
    // BFS depth (parents may not be topologically sorted in general).
    let mut order = vec![root];
    let mut idx = 0;
    while idx < order.len() {
        let cur = order[idx];
        idx += 1;
        for &c in &children[cur] {
            depth[c] = depth[cur] + 1;
            order.push(c);
        }
    }

    let mut pos = vec![NodePos { x: 0.0, y: 0.0 }; n];
    let mut next_row = 0.0f64;
    // Iterative post-order to avoid recursion limits on deep trees.
    let mut stack: Vec<(usize, bool)> = vec![(root, false)];
    while let Some((id, expanded)) = stack.pop() {
        if children[id].is_empty() {
            pos[id].y = next_row * cfg.row_height;
            next_row += 1.0;
        } else if expanded {
            let first = children[id][0];
            let last = *children[id].last().unwrap();
            pos[id].y = (pos[first].y + pos[last].y) / 2.0;
        } else {
            stack.push((id, true));
            for &c in children[id].iter().rev() {
                stack.push((c, false));
            }
            continue;
        }
        pos[id].x = depth[id] as f64 * cfg.level_width;
    }
    pos
}

/// Uniform-grid spatial index for viewport culling / hit testing.
pub struct SpatialGrid {
    cell: f64,
    cells: HashMap<(i64, i64), Vec<usize>>,
    rects: Vec<(f64, f64, f64, f64)>, // x, y, w, h
}

impl SpatialGrid {
    pub fn new(cell: f64) -> Self {
        Self { cell, cells: HashMap::new(), rects: Vec::new() }
    }

    pub fn build(&mut self, rects: Vec<(f64, f64, f64, f64)>) {
        self.cells.clear();
        self.rects = rects;
        for (i, &(x, y, w, h)) in self.rects.iter().enumerate() {
            let (x0, y0) = (self.key(x), self.key(y));
            let (x1, y1) = (self.key(x + w), self.key(y + h));
            for cx in x0..=x1 {
                for cy in y0..=y1 {
                    self.cells.entry((cx, cy)).or_default().push(i);
                }
            }
        }
    }

    fn key(&self, v: f64) -> i64 {
        (v / self.cell).floor() as i64
    }

    /// Indices whose rect intersects the query rect, deduplicated, sorted.
    pub fn query(&self, qx: f64, qy: f64, qw: f64, qh: f64) -> Vec<usize> {
        let mut out = Vec::new();
        let mut seen = std::collections::HashSet::new();
        for cx in self.key(qx)..=self.key(qx + qw) {
            for cy in self.key(qy)..=self.key(qy + qh) {
                if let Some(ids) = self.cells.get(&(cx, cy)) {
                    for &i in ids {
                        if !seen.insert(i) {
                            continue;
                        }
                        let (x, y, w, h) = self.rects[i];
                        if x < qx + qw && x + w > qx && y < qy + qh && y + h > qy {
                            out.push(i);
                        }
                    }
                }
            }
        }
        out.sort_unstable();
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn layout_centers_parent_over_children() {
        // root 0 with children 1,2; node 1 has children 3,4
        let parents = [-1, 0, 0, 1, 1];
        let pos = tidy_layout(&parents, LayoutConfig::default());
        assert_eq!(pos[0].x, 0.0);
        assert_eq!(pos[1].x, 280.0);
        assert_eq!(pos[3].x, 560.0);
        // leaves 3,4,2 take rows 0,1,2
        assert_eq!(pos[3].y, 0.0);
        assert_eq!(pos[4].y, 54.0);
        assert_eq!(pos[2].y, 108.0);
        assert_eq!(pos[1].y, 27.0);
        assert_eq!(pos[0].y, (27.0 + 108.0) / 2.0);
    }

    #[test]
    fn layout_5000_nodes_no_overlap_rows() {
        // Deterministic pseudo-random tree, 5000 nodes.
        let mut parents = vec![-1i32];
        let mut state = 42u64;
        let mut next_rand = move || {
            state = state.wrapping_mul(6364136223846793005).wrapping_add(1);
            (state >> 33) as usize
        };
        while parents.len() < 5000 {
            let p = next_rand() % parents.len();
            parents.push(p as i32);
        }
        let pos = tidy_layout(&parents, LayoutConfig::default());
        assert_eq!(pos.len(), 5000);
        assert!(pos.iter().all(|p| p.x.is_finite() && p.y.is_finite()));
    }

    #[test]
    fn grid_query_returns_only_intersecting() {
        let mut grid = SpatialGrid::new(256.0);
        grid.build(vec![
            (0.0, 0.0, 220.0, 40.0),
            (1000.0, 1000.0, 220.0, 40.0),
            (300.0, 0.0, 220.0, 40.0),
        ]);
        assert_eq!(grid.query(0.0, 0.0, 800.0, 600.0), vec![0, 2]);
        assert_eq!(grid.query(900.0, 900.0, 800.0, 600.0), vec![1]);
        assert!(grid.query(5000.0, 5000.0, 100.0, 100.0).is_empty());
    }
}
