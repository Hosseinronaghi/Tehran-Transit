//! Street routing ABI v1. All memory belongs to the calling isolate.
//! Calls are synchronous and retain no pointers across the boundary.
use std::{
    cmp::Ordering,
    collections::{BinaryHeap, HashMap},
    slice,
};
const LIMIT: usize = 5000;
struct Graph<'a> {
    data: &'a [u32],
    count: usize,
}
impl<'a> Graph<'a> {
    fn new(data: &'a [u32]) -> Option<Self> {
        let count = *data.first()? as usize;
        if count == 0 || count > 5_000_000 || data.len() < 3 * count + 2 {
            return None;
        }
        Some(Self { data, count })
    }
    fn edges(&self, i: usize) -> &[u32] {
        let base = 3 * self.count + 2;
        let a = 1 + 2 * self.count + i;
        &self.data[base + self.data[a] as usize..base + self.data[a + 1] as usize]
    }
    fn init(&self, incoming: &mut [u8]) -> bool {
        let offsets = &self.data[1 + 2 * self.count..3 * self.count + 2];
        if incoming.len() != self.count
            || offsets[0] != 0
            || offsets[self.count] as usize != self.data.len() - 3 * self.count - 2
            || offsets.windows(2).any(|x| x[0] > x[1])
            || (1..self.count).any(|i| self.y(i) < self.y(i - 1))
        {
            return false;
        }
        incoming.fill(0);
        for &edge in &self.data[3 * self.count + 2..] {
            let j = (edge >> 2) as usize;
            if j >= self.count || edge & 3 == 0 {
                return false;
            }
            incoming[j] |= (edge & 3) as u8;
        }
        true
    }
    fn y(&self, i: usize) -> f64 {
        self.data[1 + i * 2] as f64
    }
    fn x(&self, i: usize) -> f64 {
        self.data[2 + i * 2] as f64
    }
    fn dist2(&self, i: usize, y: f64, x: f64) -> f64 {
        let dx = (self.x(i) - x) * 0.903;
        let dy = (self.y(i) - y) * 1.111;
        dx * dx + dy * dy
    }
    fn meters(&self, i: usize, j: usize) -> f64 {
        self.dist2(i, self.y(j), self.x(j)).sqrt()
    }
    fn snap(&self, y: f64, x: f64, mask: u32, incoming: Option<&[u8]>) -> Option<usize> {
        let (y, x) = (y * 1e5, x * 1e5);
        let (mut lo, mut hi) = (0, self.count);
        while lo < hi {
            let mid = (lo + hi) / 2;
            if self.y(mid) < y - 85.0 {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        let mut best = 85.0 * 85.0;
        let mut found = None;
        for i in lo..self.count {
            if self.y(i) >= y + 85.0 {
                break;
            }
            let d = self.dist2(i, y, x);
            if d < best
                && match incoming {
                    Some(a) => a[i] as u32 & mask != 0,
                    None => self.edges(i).iter().any(|e| e & mask != 0),
                }
            {
                best = d;
                found = Some(i);
            }
        }
        found
    }
    fn path(&self, start: usize, end: usize, mask: u32) -> Option<Vec<usize>> {
        if start == end {
            return None;
        }
        let direct = self.meters(start, end);
        let limit = direct * (if mask == 1 { 2.8 } else { 4.0 }) + 250.0;
        let mut queue = BinaryHeap::new();
        let mut seen = HashMap::new();
        seen.insert(start, (0.0, start));
        queue.push(Node(direct, start));
        for _ in 0..LIMIT {
            let Node(score, i) = queue.pop()?;
            let cost = seen[&i].0;
            if score > cost + self.meters(i, end) {
                continue;
            }
            if i == end {
                let mut result = vec![end];
                let mut j = end;
                while j != start {
                    j = seen[&j].1;
                    result.push(j);
                }
                result.reverse();
                return Some(result);
            }
            for edge in self.edges(i) {
                if edge & mask == 0 {
                    continue;
                }
                let j = (edge >> 2) as usize;
                let g = cost + self.meters(i, j);
                if seen.get(&j).is_some_and(|v| v.0 <= g) {
                    continue;
                }
                let f = g + self.meters(j, end);
                if f <= limit {
                    seen.insert(j, (g, i));
                    queue.push(Node(f, j));
                }
            }
        }
        None
    }
}
#[derive(PartialEq)]
struct Node(f64, usize);
impl Eq for Node {}
impl Ord for Node {
    fn cmp(&self, b: &Self) -> Ordering {
        b.0.total_cmp(&self.0).then_with(|| b.1.cmp(&self.1))
    }
}
impl PartialOrd for Node {
    fn partial_cmp(&self, b: &Self) -> Option<Ordering> {
        Some(self.cmp(b))
    }
}

/// # Safety
/// data contains len aligned u32 words and flags has count writable bytes.
/// The disjoint buffers must stay valid for the duration of this call.
#[no_mangle]
pub unsafe extern "C" fn raha_init_v1(
    data: *const u32,
    len: usize,
    flags: *mut u8,
    count: usize,
) -> i32 {
    if data.is_null() || flags.is_null() || count > 5_000_000 || len > 50_000_000 {
        return -1;
    }
    std::panic::catch_unwind(|| {
        let Some(graph) = Graph::new(slice::from_raw_parts(data, len)) else {
            return -1;
        };
        if graph.init(slice::from_raw_parts_mut(flags, count)) {
            1
        } else {
            -1
        }
    })
    .unwrap_or(-1)
}
/// # Safety
/// Pass the unchanged buffers accepted by raha_init_v1 and a separate
/// output buffer of at least capacity u32 values.
#[no_mangle]
pub unsafe extern "C" fn raha_path_v1(
    data: *const u32,
    len: usize,
    flags: *const u8,
    mask: u32,
    ay: f64,
    ax: f64,
    by: f64,
    bx: f64,
    out: *mut u32,
    capacity: usize,
) -> i32 {
    if data.is_null()
        || flags.is_null()
        || out.is_null()
        || len > 50_000_000
        || !matches!(mask, 1 | 2)
        || ![ay, ax, by, bx].iter().all(|v| v.is_finite())
    {
        return -1;
    }
    std::panic::catch_unwind(|| {
        let Some(graph) = Graph::new(slice::from_raw_parts(data, len)) else {
            return -1;
        };
        let incoming = slice::from_raw_parts(flags, graph.count);
        let Some(a) = graph.snap(ay, ax, mask, None) else {
            return 0;
        };
        let Some(b) = graph.snap(by, bx, mask, Some(incoming)) else {
            return 0;
        };
        let Some(path) = graph.path(a, b, mask) else {
            return 0;
        };
        if path.len() > capacity {
            return -1;
        }
        for (k, i) in path.iter().enumerate() {
            out.add(k).write(*i as u32);
        }
        path.len() as i32
    })
    .unwrap_or(-1)
}
#[cfg(test)]
mod tests {
    use super::*;
    const DATA: [u32; 15] = [
        3, 3570000, 5140000, 3570100, 5140000, 3570200, 5140000, 0, 1, 3, 4, 7, 1, 11, 5,
    ];
    #[test]
    fn directed_edges_and_capacity() {
        let mut flags = [0; 3];
        let mut out = [0; 3];
        unsafe {
            assert_eq!(
                raha_init_v1(DATA.as_ptr(), DATA.len(), flags.as_mut_ptr(), 3),
                1
            );
            let mut run = |mask, a, b, n| {
                raha_path_v1(
                    DATA.as_ptr(),
                    DATA.len(),
                    flags.as_ptr(),
                    mask,
                    a,
                    51.4,
                    b,
                    51.4,
                    out.as_mut_ptr(),
                    n,
                )
            };
            assert_eq!(run(2, 35.7, 35.702, 2), -1);
            assert_eq!(run(2, 35.702, 35.7, 3), 0);
            assert_eq!(run(1, 35.702, 35.7, 3), 3);
            assert_eq!(run(2, 35.7, 35.702, 3), 3);
            assert_eq!(out, [0, 1, 2]);
        }
    }
    #[test]
    fn invalid_offsets_and_indices() {
        for (at, value) in [(8, 9), (11, 99), (7, 1), (14, 0)] {
            let mut bad = DATA;
            bad[at] = value;
            assert!(!Graph::new(&bad).unwrap().init(&mut [0; 3]));
        }
    }
}
mod transit;
