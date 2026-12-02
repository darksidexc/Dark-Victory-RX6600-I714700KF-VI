//! Safe gathering adapted from VIctory LITE Steel (GPL-3.0).
//! A token can move once, before it is mapped and while no writer holds it.

use super::*;
use std::sync::Weak;
use windows_sys::Win32::System::Memory::MEM_RESET;

const WINDOW: usize = 64 << 20;
const SLOTS: usize = WINDOW / PAGE;
static WINDOWS: Mutex<BTreeMap<usize, Window>> = Mutex::new(BTreeMap::new());
static WRITERS: LazyLock<Mutex<HashMap<usize, usize>>> = LazyLock::new(Default::default);
static MOVED: AtomicUsize = AtomicUsize::new(0);
static COPIED: AtomicUsize = AtomicUsize::new(0);

struct Window {
    section: Weak<Section>,
    used: Box<[bool]>,
}

pub(super) fn enabled() -> bool {
    static ON: LazyLock<bool> = LazyLock::new(|| std::env::var_os("VICTORY_GATHER").is_some_and(|v| v == "1"));
    *ON
}

/// A caller holds this from before it resolves physical tokens until it
/// has finished accessing the resulting views.
pub(super) struct Writer<'a>(&'a [usize]);

impl<'a> Writer<'a> {
    pub(super) fn begin(pages: &'a [usize]) -> Self {
        if !enabled() {
            return Self(&[]);
        }
        Self::register(pages)
    }

    fn register(pages: &'a [usize]) -> Self {
        let mut writers = WRITERS.lock().unwrap_or_else(|e| e.into_inner());
        for &token in pages {
            *writers.entry(token).or_default() += 1;
        }
        Self(pages)
    }
}

impl Drop for Writer<'_> {
    fn drop(&mut self) {
        if self.0.is_empty() {
            return;
        }
        let mut writers = WRITERS.lock().unwrap_or_else(|e| e.into_inner());
        for token in self.0 {
            if let std::collections::hash_map::Entry::Occupied(mut entry) = writers.entry(*token) {
                *entry.get_mut() -= 1;
                if *entry.get() == 0 {
                    entry.remove();
                }
            }
        }
    }
}

fn section() -> Option<Arc<Section>> {
    // SAFETY: creates a private, initially uncommitted paging-file section.
    let handle = unsafe {
        CreateFileMappingW(INVALID_HANDLE_VALUE, std::ptr::null(), PAGE_READWRITE | SEC_RESERVE, 0, WINDOW as u32, std::ptr::null())
    };
    if handle.is_null() {
        return None;
    }
    victory_gpu::title_memory_section(handle as usize, WINDOW as u64, false);
    Some(Arc::new(Section {
        handle,
        pages: SLOTS,
        window: Default::default(),
        committed: (0..SLOTS.div_ceil(64)).map(|_| AtomicU64::new(0)).collect(),
        gathered: true,
    }))
}

/// The mapping call holds PHYSICAL and a remapping guard. Existing
/// addresses are untouched. Commit and copy before publishing the new slice.
pub(super) fn pages(base: usize, tokens: &[usize]) {
    if !enabled() || on_wine() || base < 1usize << 32 || !base.is_multiple_of(PAGE) || tokens.is_empty() {
        return;
    }
    gather(base, tokens);
}

fn gather(base: usize, tokens: &[usize]) {
    let writers = WRITERS.lock().unwrap_or_else(|e| e.into_inner());
    let mut table = page_table_mut();
    let shown = SHOWN.read().unwrap_or_else(|e| e.into_inner());
    let mut windows = WINDOWS.lock().unwrap_or_else(|e| e.into_inner());
    for (i, token) in tokens.iter().enumerate() {
        let Some(old) = table.pages.get_mut(token) else { continue };
        if old.section.gathered || writers.contains_key(token) || shown.contains(old) {
            continue;
        }
        let addr = base + i * PAGE;
        let window = windows.entry(addr / WINDOW).or_insert_with(|| Window {
            section: Weak::new(),
            used: vec![false; SLOTS].into_boxed_slice(),
        });
        let section = match window.section.upgrade() {
            Some(section) => section,
            None => {
                let Some(section) = section() else { continue };
                window.used.fill(false);
                window.section = Arc::downgrade(&section);
                section
            }
        };
        let slot = addr % WINDOW / PAGE;
        if window.used[slot] {
            continue;
        }
        let committed = old.section.committed[old.index / 64].load(Ordering::Acquire) & (1 << (old.index % 64)) != 0;
        let old_ptr = if committed {
            let (Some(from), Some(to)) = (old.section.window(old.index, 1), section.window(slot, 1)) else { continue };
            // SAFETY: each pointer covers a committed page in a separate section.
            // PHYSICAL and the writer pins exclude guest aliases and writes.
            unsafe { std::ptr::copy_nonoverlapping(from as *const u8, to as *mut u8, PAGE) };
            COPIED.fetch_add(1, Ordering::Relaxed);
            Some(from)
        } else {
            None
        };
        window.used[slot] = true;
        if let Some(from) = old_ptr {
            // SAFETY: the old page is obsolete and has no current guest view.
            unsafe { VirtualAlloc(from as *const c_void, PAGE, MEM_RESET, PAGE_READWRITE) };
        }
        *old = Slice { section, index: slot };
        let moved = MOVED.fetch_add(1, Ordering::Relaxed) + 1;
        if moved.is_power_of_two() {
            tracing::info!(moved, copied = COPIED.load(Ordering::Relaxed), "safe gathering of physical pages");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn gathering_preserves_bytes_and_excludes_mapped_or_pinned_tokens() {
        if on_wine() {
            return;
        }
        let mut tokens = [0; 3];
        let mut n = tokens.len();
        assert_eq!(XMemAllocatePhysicalPages(0, &mut n, tokens.as_mut_ptr()), 1);
        let base = XMemVirtualAlloc(std::ptr::null_mut(), 4 * PAGE, MEM_RESERVE | PAGES_64K, 0, PAGE_READWRITE);
        assert!(!base.is_null());
        // Reserve separate addresses for the destination and the live alias.
        let alias = (base as usize + 3 * PAGE) as *mut c_void;
        assert_eq!(XMemMapPhysicalPages(alias, 1, tokens[2..].as_ptr()), alias);
        assert!(write_physical(&tokens[..1], 31, &[0x42, 0x34]));
        let pin = Writer::register(&tokens[1..2]);
        {
            let _physical = physical();
            let _remapping = victory_gpu::title_memory_remapping();
            gather(base as usize, &tokens);
        }
        {
            let tables = page_table();
            assert!(tables.pages[&tokens[0]].section.gathered);
            assert!(!tables.pages[&tokens[1]].section.gathered);
            assert!(!tables.pages[&tokens[2]].section.gathered);
        }
        drop(pin);
        assert_eq!(page_window(&tokens[..1], 31, 2).unwrap().bytes(), &[0x42, 0x34]);
        assert_eq!(XMemMapPhysicalPages(alias, 1, std::ptr::null()), alias);
        assert_eq!(XMemFreePhysicalPages(tokens.len(), tokens.as_ptr()), 1);
        // SAFETY: the test owns the original reservation.
        unsafe { VirtualFree(base, 0, MEM_RELEASE) };
    }
}
