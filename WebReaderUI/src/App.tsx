import { useCallback, useEffect, useRef, useState } from 'react';
import {
  BookMarked,
  BookOpen,
  Moon,
  Search,
  Sun,
  Upload,
  Wifi,
} from 'lucide-react';
import {
  deleteBookFromShelf,
  fetchBookshelf,
  fetchReadConfig,
  saveReadConfig,
} from './lib/api';
import { BookshelfView } from './components/BookshelfView';
import { ReaderView } from './components/ReaderView';
import { SearchView } from './components/SearchView';
import { UploadView } from './components/UploadView';
import {
  DEFAULT_READ_CONFIG,
  type AppSection,
  type Book,
  type ReadConfig,
  type ShelfFilter,
} from './types/book';

const LOCAL_CONFIG_KEY = 'legado_web_read_config_v2';

function loadInitialConfig(): ReadConfig {
  try {
    const raw = localStorage.getItem(LOCAL_CONFIG_KEY);
    if (raw) {
      return { ...DEFAULT_READ_CONFIG, ...(JSON.parse(raw) as Partial<ReadConfig>) };
    }
  } catch {
    // ignore
  }
  return DEFAULT_READ_CONFIG;
}

export function App() {
  const [section, setSection] = useState<AppSection>('shelf');
  const [shelfFilter, setShelfFilter] = useState<ShelfFilter>('all');
  const [books, setBooks] = useState<Book[]>([]);
  const [loading, setLoading] = useState(true);
  const [connected, setConnected] = useState(true);
  const [activeBook, setActiveBook] = useState<Book | null>(null);
  const [config, setConfig] = useState<ReadConfig>(loadInitialConfig);
  const [toast, setToast] = useState<string | null>(null);

  const toastTimerRef = useRef<number | null>(null);
  const saveConfigTimerRef = useRef<number | null>(null);

  const showToast = useCallback((message: string) => {
    setToast(message);
    if (toastTimerRef.current) window.clearTimeout(toastTimerRef.current);
    toastTimerRef.current = window.setTimeout(() => setToast(null), 2600);
  }, []);

  const refreshBookshelf = useCallback(async (): Promise<Book[]> => {
    setLoading(true);
    try {
      const list = await fetchBookshelf();
      setBooks(list);
      setConnected(true);
      return list;
    } catch (err) {
      setConnected(false);
      showToast(err instanceof Error ? err.message : '连接手机书架失败');
      return [];
    } finally {
      setLoading(false);
    }
  }, [showToast]);

  // Initial load: bookshelf + synced reading config from iPhone
  useEffect(() => {
    void refreshBookshelf();
    void fetchReadConfig().then((remote) => {
      if (remote && typeof remote === 'object') {
        setConfig((prev) => {
          const merged = { ...prev, ...remote };
          try {
            localStorage.setItem(LOCAL_CONFIG_KEY, JSON.stringify(merged));
          } catch {
            // ignore
          }
          return merged;
        });
      }
    });
  }, [refreshBookshelf]);

  const handleUpdateConfig = useCallback((patch: Partial<ReadConfig>) => {
    setConfig((prev) => {
      const next = { ...prev, ...patch };
      try {
        localStorage.setItem(LOCAL_CONFIG_KEY, JSON.stringify(next));
      } catch {
        // ignore
      }
      if (saveConfigTimerRef.current) window.clearTimeout(saveConfigTimerRef.current);
      saveConfigTimerRef.current = window.setTimeout(() => {
        void saveReadConfig(next).catch(() => {});
      }, 450);
      return next;
    });
  }, []);

  const handleDeleteBook = useCallback(
    async (book: Book) => {
      await deleteBookFromShelf(book);
      setBooks((prev) => prev.filter((b) => b.bookUrl !== book.bookUrl));
      showToast(`已移除《${book.name}》`);
    },
    [showToast],
  );

  const handleProgressSynced = useCallback((bookUrl: string, index: number, title: string) => {
    const now = Date.now();
    setBooks((prev) =>
      prev.map((b) =>
        b.bookUrl === bookUrl
          ? { ...b, durChapterIndex: index, durChapterTitle: title, durChapterTime: now }
          : b,
      ),
    );
  }, []);

  // Full-screen immersive reader when a book is open
  if (activeBook) {
    return (
      <ReaderView
        book={activeBook}
        config={config}
        onUpdateConfig={handleUpdateConfig}
        onBack={() => {
          setActiveBook(null);
          void refreshBookshelf();
        }}
        onProgressSynced={handleProgressSynced}
      />
    );
  }

  const isDark = config.uiMode === 'dark';
  const shellBg =
    config.uiMode === 'dark'
      ? 'bg-[#121316] text-zinc-100'
      : config.uiMode === 'paper'
        ? 'bg-[#F5F1E8] text-stone-900'
        : 'bg-[#F7F8FA] text-stone-900';

  const sidebarBg =
    config.uiMode === 'dark'
      ? 'bg-[#18191D] border-white/[0.07]'
      : config.uiMode === 'paper'
        ? 'bg-[#EFE9DC]/85 border-stone-300/60'
        : 'bg-white border-stone-200/80';

  const navItems: { id: AppSection; label: string; icon: React.ReactNode; badge?: number }[] = [
    { id: 'shelf', label: '我的书架', icon: <BookMarked className="h-4 w-4" />, badge: books.length },
    { id: 'search', label: '全网搜书', icon: <Search className="h-4 w-4" /> },
    { id: 'upload', label: 'Wi-Fi 传书', icon: <Upload className="h-4 w-4" /> },
  ];

  const cycleUIMode = () => {
    const order: ReadConfig['uiMode'][] = ['paper', 'light', 'dark'];
    const next = order[(order.indexOf(config.uiMode) + 1) % order.length];
    handleUpdateConfig({ uiMode: next });
  };

  return (
    <div className={`flex h-full w-full flex-col md:flex-row transition-colors duration-300 ${shellBg}`}>
      {/* Desktop Left Sidebar */}
      <aside className={`hidden w-60 shrink-0 flex-col border-r md:flex ${sidebarBg}`}>
        {/* Brand */}
        <div className="flex items-center gap-3 px-5 py-6">
          <div
            className={`flex h-9 w-9 items-center justify-center rounded-xl shadow-xs ${
              isDark ? 'bg-amber-500 text-zinc-950' : 'bg-stone-900 text-amber-300'
            }`}
          >
            <BookOpen className="h-5 w-5" />
          </div>
          <div className="min-w-0">
            <div className="font-serif-cn truncate text-base font-bold tracking-tight">
              幻彩希阅读
            </div>
            <div className="flex items-center gap-1.5 text-[11px] opacity-65">
              <span
                className={`h-1.5 w-1.5 rounded-full ${
                  connected ? 'bg-emerald-500' : 'bg-red-500'
                }`}
              />
              <span>{connected ? '局域网已连接' : '连接中断'}</span>
            </div>
          </div>
        </div>

        {/* Navigation */}
        <nav className="flex-1 space-y-1 px-3">
          {navItems.map((item) => {
            const active = section === item.id;
            return (
              <button
                key={item.id}
                type="button"
                onClick={() => setSection(item.id)}
                className={`flex w-full cursor-pointer items-center justify-between rounded-xl px-3.5 py-2.5 text-sm font-medium transition-colors ${
                  active
                    ? isDark
                      ? 'bg-amber-500/18 text-amber-300'
                      : 'bg-stone-900 text-white shadow-xs'
                    : isDark
                      ? 'text-zinc-400 hover:bg-white/5 hover:text-zinc-100'
                      : 'text-stone-600 hover:bg-black/5 hover:text-stone-900'
                }`}
              >
                <span className="flex items-center gap-2.5">
                  {item.icon}
                  {item.label}
                </span>
                {item.badge !== undefined && item.badge > 0 && (
                  <span
                    className={`rounded-full px-2 py-0.5 text-[11px] ${
                      active
                        ? isDark
                          ? 'bg-amber-500/25 text-amber-200'
                          : 'bg-white/20 text-white'
                        : isDark
                          ? 'bg-white/8 text-zinc-400'
                          : 'bg-black/6 text-stone-500'
                    }`}
                  >
                    {item.badge}
                  </span>
                )}
              </button>
            );
          })}
        </nav>

        {/* Sidebar Footer */}
        <div className={`border-t p-4 ${isDark ? 'border-white/[0.07]' : 'border-black/[0.06]'}`}>
          <button
            type="button"
            onClick={cycleUIMode}
            className={`flex w-full cursor-pointer items-center justify-between rounded-xl px-3 py-2 text-xs font-medium transition-colors ${
              isDark ? 'bg-white/5 text-zinc-300 hover:bg-white/10' : 'bg-black/5 text-stone-700 hover:bg-black/8'
            }`}
          >
            <span className="flex items-center gap-2">
              {isDark ? <Moon className="h-3.5 w-3.5 text-amber-400" /> : <Sun className="h-3.5 w-3.5 text-amber-700" />}
              外观：{config.uiMode === 'paper' ? '暖纸书房' : config.uiMode === 'light' ? '明亮素白' : '深色夜间'}
            </span>
          </button>
          <div className="mt-2.5 flex items-center gap-1.5 px-1 text-[11px] opacity-50">
            <Wifi className="h-3 w-3" />
            <span>阅读进度自动同步至手机</span>
          </div>
        </div>
      </aside>

      {/* Mobile / Narrow Top Header */}
      <header
        className={`flex items-center justify-between border-b px-4 py-3 md:hidden ${sidebarBg}`}
      >
        <div className="flex items-center gap-2">
          <BookOpen className="h-5 w-5 text-amber-600" />
          <span className="font-serif-cn text-base font-bold">幻彩希阅读</span>
        </div>
        <div className="flex items-center gap-1">
          {navItems.map((item) => (
            <button
              key={item.id}
              type="button"
              onClick={() => setSection(item.id)}
              className={`cursor-pointer rounded-lg px-2.5 py-1.5 text-xs font-medium ${
                section === item.id
                  ? isDark
                    ? 'bg-amber-500/20 text-amber-300'
                    : 'bg-stone-900 text-white'
                  : 'opacity-70'
              }`}
            >
              {item.label}
            </button>
          ))}
          <button
            type="button"
            onClick={cycleUIMode}
            className="cursor-pointer rounded-lg p-1.5 opacity-75"
          >
            {isDark ? <Sun className="h-4 w-4" /> : <Moon className="h-4 w-4" />}
          </button>
        </div>
      </header>

      {/* Main Scrollable Content Area */}
      <main className="flex-1 overflow-y-auto">
        {section === 'shelf' && (
          <BookshelfView
            books={books}
            loading={loading}
            isDark={isDark}
            filter={shelfFilter}
            onFilterChange={setShelfFilter}
            onRefresh={() => void refreshBookshelf()}
            onOpenBook={setActiveBook}
            onDeleteBook={handleDeleteBook}
            onGoUpload={() => setSection('upload')}
            onGoSearch={() => setSection('search')}
          />
        )}
        {section === 'search' && (
          <SearchView
            shelfBooks={books}
            isDark={isDark}
            onShelfUpdated={refreshBookshelf}
            onOpenBook={setActiveBook}
            onToast={showToast}
          />
        )}
        {section === 'upload' && (
          <UploadView
            isDark={isDark}
            onUploaded={async () => {
              await refreshBookshelf();
              showToast('上传完成，书架已刷新');
            }}
            onGoShelf={() => setSection('shelf')}
          />
        )}
      </main>

      {/* Floating Toast */}
      {toast && (
        <div className="pointer-events-none fixed bottom-6 left-1/2 z-50 -translate-x-1/2 rounded-full bg-stone-900/92 px-5 py-2.5 text-xs font-medium text-white shadow-xl backdrop-blur-md">
          {toast}
        </div>
      )}
    </div>
  );
}
