//! Multi-modal routing. State 0 means before boarding, 1 means walking
//! after a ride. Once off board, the previous variant is immaterial.
use std::{
    cmp::Reverse,
    collections::{BinaryHeap, HashMap},
    slice,
};
type State = (usize, usize);
struct Edge {
    to: usize,
    ride: usize,
    line: usize,
    score: f64,
    meters: f64,
}
struct Network {
    adj: Vec<Vec<usize>>,
    edges: Vec<Edge>,
}
impl Network {
    fn parse(n: usize, rows: &[[f64; 6]]) -> Option<Self> {
        let mut adj = vec![Vec::new(); n];
        let mut edges = Vec::with_capacity(rows.len());
        for (i, &[a, b, r, l, score, meters]) in rows.iter().enumerate() {
            if [a, b, r, l]
                .iter()
                .any(|v| !v.is_finite() || *v < 0.0 || *v > u32::MAX as f64 || v.fract() != 0.0)
                || b as usize >= n
                || r == 1.0
                || (r == 0.0) != (l == 0.0)
                || !score.is_finite()
                || score < 0.0
                || !meters.is_finite()
                || meters < 0.0
            {
                return None;
            }
            adj.get_mut(a as usize)?.push(i);
            edges.push(Edge {
                to: b as usize,
                ride: r as usize,
                line: l as usize,
                score,
                meters,
            });
        }
        Some(Self { adj, edges })
    }
    fn search(&self, from: usize, to: usize, mode: usize, avoid: Option<usize>) -> Vec<usize> {
        let start = (from, 0usize);
        let mut best: HashMap<State, (f64, State, usize)> =
            HashMap::from([(start, (0.0, start, 0))]);
        let mut heap = BinaryHeap::from([Reverse((0u64, start))]);
        while let Some(Reverse((bits, state))) = heap.pop() {
            let cost = f64::from_bits(bits);
            if cost > best[&state].0 {
                continue;
            }
            let (at, prev) = state;
            if at == to {
                let mut path = Vec::new();
                let mut cursor = state;
                while cursor != start {
                    let (_, parent, index) = best[&cursor];
                    path.push(index);
                    cursor = parent;
                }
                path.reverse();
                return path;
            }
            for &index in &self.adj[at] {
                let e = &self.edges[index];
                if Some(e.line) == avoid {
                    continue;
                }
                let walk = e.ride == 0;
                let next = (e.to, if walk { usize::from(prev != 0) } else { e.ride });
                let change = if !walk && prev != 0 && prev != e.ride {
                    if mode == 1 {
                        3200.0
                    } else {
                        440.0
                    }
                } else {
                    0.0
                };
                let score = cost
                    + e.score
                    + change
                    + if walk && mode == 2 {
                        8.0 * e.meters
                    } else {
                        0.0
                    };
                if score < best.get(&next).map_or(f64::INFINITY, |v| v.0) {
                    best.insert(next, (score, state, index));
                    // Positive IEEE-754 doubles have the same order as their unsigned bits.
                    heap.push(Reverse((score.to_bits(), next)));
                }
            }
        }
        Vec::new()
    }
    fn batch(&self, from: usize, to: usize, mode: usize, out: &mut [u32]) -> Option<i32> {
        let mut pos = 0;
        let mut paths = Vec::new();
        for pref in std::iter::once(mode).chain((0..3).filter(|p| *p != mode)) {
            let path = self.search(from, to, pref, None);
            if path.is_empty() {
                return Some(0);
            }
            if !paths.contains(&path) {
                paths.push(path)
            }
        }
        if let Some(line) = paths[0]
            .iter()
            .map(|&i| self.edges[i].line)
            .find(|l| *l != 0)
        {
            // The caller may merge variants with the same board/alight stops.
            if paths.len() < 3 {
                let extra = self.search(from, to, mode, Some(line));
                if !extra.is_empty() && !paths.contains(&extra) {
                    paths.push(extra)
                }
            }
        }
        for path in paths {
            *out.get_mut(pos)? = path.len() as u32;
            pos += 1;
            for i in path {
                *out.get_mut(pos)? = i as u32;
                pos += 1
            }
        }
        Some(pos as i32)
    }
}
/// # Safety
/// rows points to m aligned six-double rows. out is a disjoint writable
/// buffer of cap words. Neither pointer is retained after this call.
#[no_mangle]
pub unsafe extern "C" fn raha_transit_v1(
    rows: *const [f64; 6],
    m: usize,
    n: usize,
    from: usize,
    to: usize,
    mode: usize,
    out: *mut u32,
    cap: usize,
) -> i32 {
    if rows.is_null()
        || out.is_null()
        || m > 2_000_000
        || n > 300_000
        || from >= n
        || to >= n
        || mode > 2
        || cap > 10_000_000
    {
        return -1;
    }
    let Some(g) = Network::parse(n, slice::from_raw_parts(rows, m)) else {
        return -1;
    };
    g.batch(from, to, mode, slice::from_raw_parts_mut(out, cap))
        .unwrap_or(-1)
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn transfers_and_direction() {
        let g = Network::parse(
            4,
            &[
                [0., 1., 2., 1., 10., 1.],
                [1., 2., 0., 0., 30., 5.],
                [2., 3., 2., 1., 10., 1.],
                [0., 3., 3., 2., 480., 1.],
            ],
        )
        .unwrap();
        assert_eq!(g.search(0, 3, 0, None), [3]);
        assert_eq!(g.search(0, 3, 0, Some(2)), [0, 1, 2]);
        assert!(g.search(3, 0, 0, None).is_empty());
        assert_eq!(g.batch(0, 3, 0, &mut [0; 1]), None);
    }
    #[test]
    fn malformed() {
        assert!(Network::parse(2, &[[0., 2., 0., 0., 1., 1.]]).is_none());
        assert!(Network::parse(2, &[[0., 1., 0., 0., f64::NAN, 0.]]).is_none());
    }
}
