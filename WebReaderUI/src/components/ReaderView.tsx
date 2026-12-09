import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  ArrowLeft,
  ArrowUp,
  ArrowUpDown,
  Check,
  ChevronLeft,
  ChevronRight,
  Columns2,
  List,
  Loader2,
  Maximize2,
  Minimize2,
  Minus,
  Moon,
  Plus,
  RefreshCw,
  Search,
  SlidersHorizontal,
  Square,
  Sun,
  X,
} from 'lucide-react';
import {
  fetchBookContent,
  fetchChapterList,
  getImageProxyURL,
  saveBookProgress,
} from '../lib/api';
import { FONT_OPTIONS, READER_THEMES } from '../lib/themes';
import type { Book, Chapter, ReadConfig, ThemeId } from '../types/book';

interface ReaderViewProps {
  book: Book;
  config: ReadConfig;
  onUpdateConfig: (next: Partial<ReadConfig>) => void;
  onBack: () => void;
  onProgressSynced: (bookUrl: string, index: number, title: string) => void;
}

type ContentBlock =
  | { kind: 'text'; text: string }
  | { kind: 'image'; src: string };

function parseContentBlocks(raw: string, bookUrl: string): ContentBlock[] {
  const blocks: ContentBlock[] = [];
  const imgRegex = /<img\b[^>]*\bsrc=["']([^"']+)["'][^>]*>/gi;
  let cursor = 0;
  let match: RegExpExecArray | null;

  const pushText = (chunk: string) => {
    const lines = chunk.split(/\r?\n/);
    for (const line of lines) {
      const cleaned = line.trim();
      if (cleaned) {
        blocks.push({ kind: 'text', text: cleaned });
      }
    }
  };

  while ((match = imgRegex.exec(raw)) !== null) {
    if (match.index > cursor) {
      pushText(raw.slice(cursor, match.index));
    }
    const rawSrc = match[1].trim();
    if (rawSrc) {
      blocks.push({
        kind: 'image',
        src: rawSrc.startsWith('data:') ? rawSrc : getImageProxyURL(bookUrl, rawSrc),
      });
    }
    cursor = match.index + match[0].length;
  }

  if (cursor < raw.length) {
    pushText(raw.slice(cursor));
  }
  return blocks;
}

export function ReaderView({
  book,
  config,
  onUpdateConfig,
  onBack,
  onProgressSynced,
}: ReaderViewProps) {
  const theme = READER_THEMES[config.theme] ?? READER_THEMES.paper;
  const fontSpec = FONT_OPTIONS.find((f) => f.id === config.fontFamily) ?? FONT_OPTIONS[0];
  const isComic = book.type === 2;

  const [chapters, setChapters] = useState<Chapter[]>([]);
  const [tocLoading, setTocLoading] = useState(true);
  const [tocError, setTocError] = useState('');
  const [chapterIndex, setChapterIndex] = useState(Math.max(0, book.durChapterIndex || 0));

  const [content, setContent] = useState('');
  const [contentLoading, setContentLoading] = useState(true);
  const [contentError, setContentError] = useState('');

  const [tocOpen, setTocOpen] = useState(false);
  const [tocQuery, setTocQuery] = useState('');
  const [tocReversed, setTocReversed] = useState(false);
  const [tocLimit, setTocLimit] = useState(200);

  const [settingsOpen, setSettingsOpen] = useState(false);
  const [isFullscreen, setIsFullscreen] = useState(false);
  const [syncState, setSyncState] = useState<'idle' | 'syncing' | 'synced'>('idle');
  const [lightboxSrc, setLightboxSrc] = useState<string | null>(null);
  const [scrollPercent, setScrollPercent] = useState(0);

  const scrollContainerRef = useRef<HTMLDivElement | null>(null);
  const activeChapterItemRef = useRef<HTMLButtonElement | null>(null);
  const contentCacheRef = useRef<Map<number, string>>(new Map());
  const requestSeqRef = useRef(0);

  const currentChapter = chapters[chapterIndex] ?? null;

  // Load TOC when book opens
  const loadTOC = useCallback(
    async (forceRefresh = false) => {
      setTocLoading(true);
      setTocError('');
      try {
        const list = await fetchChapterList(book.bookUrl, forceRefresh);
        setChapters(list);
        if (list.length > 0) {
          setChapterIndex((prev) => Math.min(Math.max(0, prev), list.length - 1));
        }
      } catch (err) {
        setTocError(err instanceof Error ? err.message : '目录加载失败');
      } finally {
        setTocLoading(false);
      }
    },
    [book.bookUrl],
  );

  useEffect(() => {
    contentCacheRef.current.clear();
    setChapterIndex(Math.max(0, book.durChapterIndex || 0));
    void loadTOC(false);
  }, [book.bookUrl, book.durChapterIndex, loadTOC]);

  // Load current chapter + prefetch next chapter + sync progress
  useEffect(() => {
    if (tocLoading || chapters.length === 0) return;
    const ch = chapters[chapterIndex];
    if (!ch) return;

    const seq = ++requestSeqRef.current;
    const cached = contentCacheRef.current.get(chapterIndex);

    const applyAndSync = (text: string) => {
      if (seq !== requestSeqRef.current) return;
      setContent(text);
      setContentLoading(false);
      setContentError('');
      scrollContainerRef.current?.scrollTo({ top: 0, behavior: 'instant' as ScrollBehavior });
      setScrollPercent(0);

      // Sync progress to iPhone
      setSyncState('syncing');
      void saveBookProgress({
        bookUrl: book.bookUrl,
        name: book.name,
        author: book.author,
        durChapterIndex: chapterIndex,
        durChapterPos: 0,
        durChapterTitle: ch.title,
      })
        .then(() => {
          if (seq === requestSeqRef.current) {
            setSyncState('synced');
            onProgressSynced(book.bookUrl, chapterIndex, ch.title);
          }
        })
        .catch(() => {
          if (seq === requestSeqRef.current) setSyncState('idle');
        });

      // Quietly prefetch next chapter in memory
      const nextIdx = chapterIndex + 1;
      if (nextIdx < chapters.length && !contentCacheRef.current.has(nextIdx)) {
        void fetchBookContent(book.bookUrl, nextIdx)
          .then((nextText) => {
            contentCacheRef.current.set(nextIdx, nextText);
          })
          .catch(() => {
            // prefetch failure is silent
          });
      }
    };

    if (cached !== undefined) {
      applyAndSync(cached);
      return;
    }

    setContentLoading(true);
    setContentError('');
    void fetchBookContent(book.bookUrl, chapterIndex)
      .then((text) => {
        contentCacheRef.current.set(chapterIndex, text);
        applyAndSync(text);
      })
      .catch((err) => {
        if (seq !== requestSeqRef.current) return;
        setContentLoading(false);
        setContentError(err instanceof Error ? err.message : '章节内容加载失败');
      });
  }, [book.author, book.bookUrl, book.name, chapterIndex, chapters, onProgressSynced, tocLoading]);

  const goPrev = useCallback(() => {
    setChapterIndex((idx) => (idx > 0 ? idx - 1 : idx));
  }, []);

  const goNext = useCallback(() => {
    setChapterIndex((idx) => (idx < chapters.length - 1 ? idx + 1 : idx));
  }, [chapters.length]);

  const toggleFullscreen = useCallback(() => {
    if (!document.fullscreenElement) {
      void document.documentElement.requestFullscreen().catch(() => {});
    } else {
      void document.exitFullscreen().catch(() => {});
    }
  }, []);

  useEffect(() => {
    const onFsChange = () => setIsFullscreen(Boolean(document.fullscreenElement));
    document.addEventListener('fullscreenchange', onFsChange);
    return () => document.removeEventListener('fullscreenchange', onFsChange);
  }, []);

  // Keyboard shortcuts
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      const target = e.target as HTMLElement | null;
      if (target && ['INPUT', 'TEXTAREA', 'SELECT'].includes(target.tagName)) return;

      if (e.key === 'Escape') {
        if (lightboxSrc) {
          setLightboxSrc(null);
        } else if (settingsOpen) {
          setSettingsOpen(false);
        } else if (tocOpen) {
          setTocOpen(false);
        }
        return;
      }
      if (e.key === 'ArrowLeft') {
        e.preventDefault();
        goPrev();
      } else if (e.key === 'ArrowRight') {
        e.preventDefault();
        goNext();
      } else if (e.key === 't' || e.key === 'T') {
        e.preventDefault();
        setTocOpen((v) => !v);
        setSettingsOpen(false);
      } else if (e.key === 's' || e.key === 'S') {
        e.preventDefault();
        setSettingsOpen((v) => !v);
        setTocOpen(false);
      } else if (e.key === 'f' || e.key === 'F') {
        e.preventDefault();
        toggleFullscreen();
      } else if (e.key === 'j' || e.key === 'J') {
        scrollContainerRef.current?.scrollBy({ top: 320, behavior: 'smooth' });
      } else if (e.key === 'k' || e.key === 'K') {
        scrollContainerRef.current?.scrollBy({ top: -320, behavior: 'smooth' });
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [goNext, goPrev, lightboxSrc, settingsOpen, tocOpen, toggleFullscreen]);

  // Auto-scroll TOC drawer to current chapter when opened
  useEffect(() => {
    if (!tocOpen) return;
    setTocLimit(Math.max(200, chapterIndex + 80));
    const timer = window.setTimeout(() => {
      activeChapterItemRef.current?.scrollIntoView({ block: 'center', behavior: 'instant' as ScrollBehavior });
    }, 60);
    return () => window.clearTimeout(timer);
  }, [tocOpen, chapterIndex]);

  const blocks = useMemo(() => parseContentBlocks(content, book.bookUrl), [content, book.bookUrl]);

  const displayedChapters = useMemo(() => {
    const q = tocQuery.trim().toLowerCase();
    let list = chapters.map((ch, idx) => ({ ch, idx }));
    if (tocReversed) list = [...list].reverse();
    if (q) {
      list = list.filter(({ ch }) => ch.title.toLowerCase().includes(q));
    }
    return list;
  }, [chapters, tocQuery, tocReversed]);

  const bookProgressPct =
    chapters.length > 0 ? Math.round(((chapterIndex + 1) / chapters.length) * 100) : 0;

  const handleScroll = () => {
    const el = scrollContainerRef.current;
    if (!el) return;
    const maxScroll = el.scrollHeight - el.clientHeight;
    if (maxScroll <= 0) {
      setScrollPercent(100);
    } else {
      setScrollPercent(Math.min(100, Math.max(0, Math.round((el.scrollTop / maxScroll) * 100))));
    }
  };

  const quickToggleNight = () => {
    if (theme.isDark) {
      onUpdateConfig({ theme: 'paper' });
    } else {
      onUpdateConfig({ theme: 'slate' });
    }
  };

  const retryChapter = () => {
    contentCacheRef.current.delete(chapterIndex);
    setContentLoading(true);
    setContentError('');
    void fetchBookContent(book.bookUrl, chapterIndex)
      .then((text) => {
        contentCacheRef.current.set(chapterIndex, text);
        setContent(text);
        setContentLoading(false);
      })
      .catch((err) => {
        setContentLoading(false);
        setContentError(err instanceof Error ? err.message : '加载失败');
      });
  };

  return (
    <div
      className="relative flex h-full w-full flex-col overflow-hidden transition-colors duration-300"
      style={{ backgroundColor: theme.pageBg, color: theme.text }}
    >
      {/* Top Progress Hairline */}
      <div className="h-0.5 w-full shrink-0" style={{ backgroundColor: theme.border }}>
        <div
          className="h-full transition-all duration-300"
          style={{ width: `${bookProgressPct}%`, backgroundColor: theme.accent }}
        />
      </div>

      {/* Top Glass Header */}
      <header
        className="z-20 flex h-13 shrink-0 items-center justify-between gap-3 border-b px-4 sm:px-6 backdrop-blur-md transition-colors"
        style={{
          backgroundColor: theme.isDark ? 'rgba(20,21,23,0.82)' : 'rgba(255,255,255,0.68)',
          borderColor: theme.border,
        }}
      >
        <div className="flex min-w-0 items-center gap-3">
          <button
            type="button"
            onClick={onBack}
            className="inline-flex shrink-0 cursor-pointer items-center gap-1.5 rounded-xl px-2.5 py-1.5 text-xs font-medium transition-opacity hover:opacity-75"
            style={{ backgroundColor: theme.border }}
          >
            <ArrowLeft className="h-3.5 w-3.5" />
            书架
          </button>
          <div className="min-w-0">
            <div className="flex items-center gap-2">
              <span className="truncate text-sm font-semibold">{book.name}</span>
              {chapters.length > 0 && (
                <span className="hidden shrink-0 text-xs sm:inline" style={{ color: theme.muted }}>
                  {chapterIndex + 1} / {chapters.length}
                </span>
              )}
            </div>
            <p className="truncate text-[11px]" style={{ color: theme.muted }}>
              {currentChapter?.title || (tocLoading ? '正在加载目录...' : book.author)}
            </p>
          </div>
        </div>

        <div className="flex shrink-0 items-center gap-2">
          {syncState === 'synced' && (
            <span
              className="hidden items-center gap-1 rounded-full px-2.5 py-1 text-[11px] sm:inline-flex"
              style={{ backgroundColor: theme.border, color: theme.muted }}
            >
              <Check className="h-3 w-3 text-emerald-500" />
              已同步手机
            </span>
          )}
          <button
            type="button"
            onClick={() => {
              setTocOpen((v) => !v);
              setSettingsOpen(false);
            }}
            className="inline-flex cursor-pointer items-center gap-1.5 rounded-xl px-3 py-1.5 text-xs font-medium transition-opacity hover:opacity-80 lg:hidden"
            style={{ backgroundColor: theme.border }}
          >
            <List className="h-3.5 w-3.5" />
            目录
          </button>
          <button
            type="button"
            onClick={() => {
              setSettingsOpen((v) => !v);
              setTocOpen(false);
            }}
            className="inline-flex cursor-pointer items-center gap-1.5 rounded-xl px-3 py-1.5 text-xs font-medium transition-opacity hover:opacity-80 lg:hidden"
            style={{ backgroundColor: theme.border }}
          >
            <SlidersHorizontal className="h-3.5 w-3.5" />
            排版
          </button>
        </div>
      </header>

      {/* Main Scrollable Reading Canvas */}
      <div
        ref={scrollContainerRef}
        onScroll={handleScroll}
        className="relative flex-1 overflow-y-auto px-3 py-6 sm:px-8 sm:py-10"
      >
        <article
          className="mx-auto min-h-[calc(100vh-140px)] rounded-2xl border px-6 py-8 shadow-sm transition-all duration-300 sm:px-14 sm:py-12"
          style={{
            maxWidth: `${isComic ? Math.max(config.pageWidth, 900) : config.pageWidth}px`,
            backgroundColor: theme.canvasBg,
            borderColor: theme.border,
          }}
        >
          {/* Chapter Title Header */}
          {currentChapter && (
            <div className="mb-8 border-b pb-5" style={{ borderColor: theme.border }}>
              <div className="mb-2 flex items-center justify-between text-xs" style={{ color: theme.muted }}>
                <span>{book.name}</span>
                <span>
                  第 {chapterIndex + 1} 章 · 本章 {scrollPercent}%
                </span>
              </div>
              <h1
                className={`${fontSpec.className} text-2xl font-bold leading-snug tracking-tight sm:text-3xl`}
              >
                {currentChapter.title}
              </h1>
            </div>
          )}

          {/* States */}
          {tocError ? (
            <div className="py-20 text-center">
              <p className="text-sm text-red-500">{tocError}</p>
              <button
                type="button"
                onClick={() => void loadTOC(true)}
                className="mt-4 inline-flex cursor-pointer items-center gap-1.5 rounded-xl px-4 py-2 text-xs font-medium"
                style={{ backgroundColor: theme.border }}
              >
                <RefreshCw className="h-3.5 w-3.5" />
                重新获取目录
              </button>
            </div>
          ) : contentLoading || tocLoading ? (
            <div className="flex flex-col items-center justify-center py-28" style={{ color: theme.muted }}>
              <Loader2 className="mb-3 h-7 w-7 animate-spin" style={{ color: theme.accent }} />
              <p className="text-sm">{tocLoading ? '正在获取目录...' : '正在加载章节内容...'}</p>
            </div>
          ) : contentError ? (
            <div className="py-20 text-center">
              <p className="text-sm text-red-500">{contentError}</p>
              <button
                type="button"
                onClick={retryChapter}
                className="mt-4 inline-flex cursor-pointer items-center gap-1.5 rounded-xl px-4 py-2 text-xs font-medium"
                style={{ backgroundColor: theme.border }}
              >
                <RefreshCw className="h-3.5 w-3.5" />
                重新加载本章
              </button>
            </div>
          ) : isComic ? (
            /* Comic Strip Mode */
            <div className="flex flex-col items-center gap-1">
              {blocks.map((block, i) =>
                block.kind === 'image' ? (
                  <img
                    key={i}
                    src={block.src}
                    alt={`第 ${i + 1} 页`}
                    loading="lazy"
                    onClick={() => setLightboxSrc(block.src)}
                    className="max-w-full cursor-zoom-in rounded-sm select-none"
                  />
                ) : (
                  <p key={i} className="my-2 text-sm" style={{ color: theme.muted }}>
                    {block.text}
                  </p>
                ),
              )}
            </div>
          ) : (
            /* Novel Editorial Typography Mode */
            <div
              className={`${fontSpec.className} ${
                config.layout === 'dual' ? 'lg:columns-2 lg:gap-12' : ''
              }`}
              style={{
                fontSize: `${config.fontSize}px`,
                lineHeight: config.lineHeight,
                letterSpacing: '0.015em',
                wordBreak: 'break-word',
              }}
            >
              {blocks.map((block, i) =>
                block.kind === 'image' ? (
                  <figure key={i} className="my-6 flex justify-center break-inside-avoid">
                    <img
                      src={block.src}
                      alt="插图"
                      loading="lazy"
                      onClick={() => setLightboxSrc(block.src)}
                      className="max-h-[75vh] max-w-full cursor-zoom-in rounded-xl shadow-sm"
                    />
                  </figure>
                ) : (
                  <p
                    key={i}
                    style={{
                      marginBottom: `${config.paragraphSpacing}em`,
                      textIndent: config.textIndent ? '2em' : '0',
                    }}
                  >
                    {block.text}
                  </p>
                ),
              )}
            </div>
          )}

          {/* Bottom Chapter Navigation Bar */}
          {!tocLoading && chapters.length > 0 && (
            <div
              className="mt-14 flex items-center justify-between gap-3 border-t pt-6"
              style={{ borderColor: theme.border }}
            >
              <button
                type="button"
                disabled={chapterIndex <= 0}
                onClick={goPrev}
                className="inline-flex cursor-pointer items-center gap-1.5 rounded-xl border px-4 py-2.5 text-sm font-medium transition-opacity hover:opacity-80 disabled:cursor-not-allowed disabled:opacity-35"
                style={{ borderColor: theme.border }}
              >
                <ChevronLeft className="h-4 w-4" />
                上一章
              </button>

              <button
                type="button"
                onClick={() => setTocOpen(true)}
                className="cursor-pointer rounded-xl px-4 py-2 text-xs font-medium transition-opacity hover:opacity-75"
                style={{ color: theme.muted }}
              >
                目录 ({chapterIndex + 1}/{chapters.length})
              </button>

              <button
                type="button"
                disabled={chapterIndex >= chapters.length - 1}
                onClick={goNext}
                className="inline-flex cursor-pointer items-center gap-1.5 rounded-xl px-5 py-2.5 text-sm font-medium text-white shadow-xs transition-opacity hover:opacity-90 disabled:cursor-not-allowed disabled:opacity-35"
                style={{ backgroundColor: theme.accent }}
              >
                下一章
                <ChevronRight className="h-4 w-4" />
              </button>
            </div>
          )}
        </article>
      </div>

      {/* WeRead-Style Floating Right Action Rail (Desktop) */}
      <aside
        className="fixed right-5 top-1/2 z-30 hidden -translate-y-1/2 flex-col gap-1.5 rounded-2xl border p-1.5 shadow-lg backdrop-blur-md lg:flex"
        style={{
          backgroundColor: theme.panelBg,
          borderColor: theme.border,
        }}
      >
        <RailButton
          icon={<List className="h-4 w-4" />}
          label="目录 (T)"
          active={tocOpen}
          accent={theme.accent}
          onClick={() => {
            setTocOpen((v) => !v);
            setSettingsOpen(false);
          }}
        />
        <RailButton
          icon={<SlidersHorizontal className="h-4 w-4" />}
          label="排版 (S)"
          active={settingsOpen}
          accent={theme.accent}
          onClick={() => {
            setSettingsOpen((v) => !v);
            setTocOpen(false);
          }}
        />
        <RailButton
          icon={theme.isDark ? <Sun className="h-4 w-4" /> : <Moon className="h-4 w-4" />}
          label={theme.isDark ? '日间' : '夜间'}
          accent={theme.accent}
          onClick={quickToggleNight}
        />
        <div className="my-0.5 h-px w-full" style={{ backgroundColor: theme.border }} />
        <RailButton
          icon={<ChevronLeft className="h-4 w-4" />}
          label="上章 (←)"
          disabled={chapterIndex <= 0}
          accent={theme.accent}
          onClick={goPrev}
        />
        <RailButton
          icon={<ChevronRight className="h-4 w-4" />}
          label="下章 (→)"
          disabled={chapterIndex >= chapters.length - 1}
          accent={theme.accent}
          onClick={goNext}
        />
        <div className="my-0.5 h-px w-full" style={{ backgroundColor: theme.border }} />
        <RailButton
          icon={isFullscreen ? <Minimize2 className="h-4 w-4" /> : <Maximize2 className="h-4 w-4" />}
          label="全屏 (F)"
          accent={theme.accent}
          onClick={toggleFullscreen}
        />
        <RailButton
          icon={<ArrowUp className="h-4 w-4" />}
          label="顶部"
          accent={theme.accent}
          onClick={() => scrollContainerRef.current?.scrollTo({ top: 0, behavior: 'smooth' })}
        />
      </aside>

      {/* TOC Slide-Over Drawer */}
      {tocOpen && (
        <div
          className="fixed inset-0 z-40 flex bg-black/35 backdrop-blur-[2px]"
          onClick={() => setTocOpen(false)}
        >
          <div
            onClick={(e) => e.stopPropagation()}
            className="flex h-full w-full max-w-sm flex-col border-r shadow-2xl"
            style={{ backgroundColor: theme.panelBg, borderColor: theme.border }}
          >
            <div
              className="flex items-center justify-between border-b px-5 py-4"
              style={{ borderColor: theme.border }}
            >
              <div>
                <h2 className="text-base font-semibold">目录</h2>
                <p className="text-xs" style={{ color: theme.muted }}>
                  共 {chapters.length} 章 · 当前第 {chapterIndex + 1} 章
                </p>
              </div>
              <div className="flex items-center gap-1">
                <button
                  type="button"
                  title="正序 / 倒序"
                  onClick={() => setTocReversed((v) => !v)}
                  className="cursor-pointer rounded-lg p-2 transition-opacity hover:opacity-75"
                  style={{ color: theme.muted }}
                >
                  <ArrowUpDown className="h-4 w-4" />
                </button>
                <button
                  type="button"
                  title="刷新书源目录"
                  onClick={() => void loadTOC(true)}
                  className="cursor-pointer rounded-lg p-2 transition-opacity hover:opacity-75"
                  style={{ color: theme.muted }}
                >
                  <RefreshCw className={`h-4 w-4 ${tocLoading ? 'animate-spin' : ''}`} />
                </button>
                <button
                  type="button"
                  onClick={() => setTocOpen(false)}
                  className="cursor-pointer rounded-lg p-2 transition-opacity hover:opacity-75"
                  style={{ color: theme.muted }}
                >
                  <X className="h-4 w-4" />
                </button>
              </div>
            </div>

            <div className="border-b px-4 py-3" style={{ borderColor: theme.border }}>
              <div className="relative">
                <Search
                  className="pointer-events-none absolute left-3 top-1/2 h-3.5 w-3.5 -translate-y-1/2"
                  style={{ color: theme.muted }}
                />
                <input
                  type="text"
                  value={tocQuery}
                  onChange={(e) => setTocQuery(e.target.value)}
                  placeholder="快速查找章节..."
                  className="w-full rounded-xl border py-2 pl-8 pr-3 text-xs outline-none"
                  style={{
                    borderColor: theme.border,
                    backgroundColor: theme.canvasBg,
                    color: theme.text,
                  }}
                />
              </div>
            </div>

            <div className="flex-1 overflow-y-auto px-2 py-2">
              {displayedChapters.slice(0, tocLimit).map(({ ch, idx }) => {
                const active = idx === chapterIndex;
                return (
                  <button
                    key={`${idx}-${ch.url}`}
                    ref={active ? activeChapterItemRef : null}
                    type="button"
                    onClick={() => {
                      setChapterIndex(idx);
                      setTocOpen(false);
                    }}
                    className="flex w-full cursor-pointer items-center justify-between gap-2 rounded-xl px-3 py-2.5 text-left text-xs transition-colors"
                    style={{
                      backgroundColor: active ? `${theme.accent}20` : 'transparent',
                      color: active ? theme.accent : theme.text,
                      fontWeight: active ? 600 : 400,
                    }}
                  >
                    <span className="truncate">{ch.title}</span>
                    {ch.isVip && (
                      <span className="shrink-0 rounded bg-amber-500/15 px-1.5 py-0.5 text-[10px] text-amber-500">
                        VIP
                      </span>
                    )}
                  </button>
                );
              })}

              {displayedChapters.length > tocLimit && (
                <button
                  type="button"
                  onClick={() => setTocLimit((n) => n + 300)}
                  className="mt-2 w-full cursor-pointer rounded-xl py-2.5 text-center text-xs font-medium"
                  style={{ backgroundColor: theme.border, color: theme.muted }}
                >
                  显示更多章节（剩余 {displayedChapters.length - tocLimit} 章）
                </button>
              )}
            </div>
          </div>
        </div>
      )}

      {/* Typography & Theme Settings Drawer */}
      {settingsOpen && (
        <div
          className="fixed inset-0 z-40 flex justify-end bg-black/25 backdrop-blur-[1px]"
          onClick={() => setSettingsOpen(false)}
        >
          <div
            onClick={(e) => e.stopPropagation()}
            className="flex h-full w-full max-w-xs flex-col border-l shadow-2xl"
            style={{ backgroundColor: theme.panelBg, borderColor: theme.border }}
          >
            <div
              className="flex items-center justify-between border-b px-5 py-4"
              style={{ borderColor: theme.border }}
            >
              <h2 className="text-base font-semibold">阅读排版</h2>
              <button
                type="button"
                onClick={() => setSettingsOpen(false)}
                className="cursor-pointer rounded-lg p-1.5"
                style={{ color: theme.muted }}
              >
                <X className="h-4 w-4" />
              </button>
            </div>

            <div className="flex-1 space-y-6 overflow-y-auto px-5 py-5 text-xs">
              {/* Theme Swatches */}
              <div>
                <p className="mb-2.5 font-medium" style={{ color: theme.muted }}>
                  阅读主题
                </p>
                <div className="grid grid-cols-5 gap-2">
                  {(Object.keys(READER_THEMES) as ThemeId[]).map((id) => {
                    const spec = READER_THEMES[id];
                    const selected = config.theme === id;
                    return (
                      <button
                        key={id}
                        type="button"
                        onClick={() => onUpdateConfig({ theme: id })}
                        className="flex cursor-pointer flex-col items-center gap-1.5"
                      >
                        <span
                          className="flex h-9 w-9 items-center justify-center rounded-full border-2 transition-transform hover:scale-105"
                          style={{
                            backgroundColor: spec.swatchBg,
                            borderColor: selected ? theme.accent : spec.swatchRing,
                          }}
                        >
                          {selected && (
                            <Check
                              className="h-4 w-4"
                              style={{ color: spec.isDark ? '#fff' : '#111' }}
                            />
                          )}
                        </span>
                        <span className="text-[10px]" style={{ color: theme.muted }}>
                          {spec.label}
                        </span>
                      </button>
                    );
                  })}
                </div>
              </div>

              {/* Font Family */}
              <div>
                <p className="mb-2.5 font-medium" style={{ color: theme.muted }}>
                  正文字体
                </p>
                <div className="grid grid-cols-2 gap-2">
                  {FONT_OPTIONS.map((f) => {
                    const selected = config.fontFamily === f.id;
                    return (
                      <button
                        key={f.id}
                        type="button"
                        onClick={() => onUpdateConfig({ fontFamily: f.id })}
                        className={`cursor-pointer rounded-xl border px-3 py-2 text-left transition-colors ${f.className}`}
                        style={{
                          borderColor: selected ? theme.accent : theme.border,
                          backgroundColor: selected ? `${theme.accent}18` : 'transparent',
                        }}
                      >
                        <div className="text-sm font-medium">{f.label}</div>
                        <div className="text-[10px]" style={{ color: theme.muted }}>
                          {f.sample}
                        </div>
                      </button>
                    );
                  })}
                </div>
              </div>

              {/* Font Size Stepper */}
              <div>
                <div className="mb-2 flex items-center justify-between">
                  <span className="font-medium" style={{ color: theme.muted }}>
                    字号大小
                  </span>
                  <span className="font-mono font-semibold">{config.fontSize} px</span>
                </div>
                <div className="flex items-center gap-2">
                  <button
                    type="button"
                    onClick={() =>
                      onUpdateConfig({ fontSize: Math.max(14, config.fontSize - 1) })
                    }
                    className="cursor-pointer rounded-xl border p-2"
                    style={{ borderColor: theme.border }}
                  >
                    <Minus className="h-3.5 w-3.5" />
                  </button>
                  <input
                    type="range"
                    min={14}
                    max={30}
                    step={1}
                    value={config.fontSize}
                    onChange={(e) => onUpdateConfig({ fontSize: Number(e.target.value) })}
                    className="flex-1 accent-amber-600"
                  />
                  <button
                    type="button"
                    onClick={() =>
                      onUpdateConfig({ fontSize: Math.min(30, config.fontSize + 1) })
                    }
                    className="cursor-pointer rounded-xl border p-2"
                    style={{ borderColor: theme.border }}
                  >
                    <Plus className="h-3.5 w-3.5" />
                  </button>
                </div>
              </div>

              {/* Line Height */}
              <div>
                <div className="mb-2 flex items-center justify-between">
                  <span className="font-medium" style={{ color: theme.muted }}>
                    行距
                  </span>
                  <span className="font-mono font-semibold">{config.lineHeight.toFixed(1)}</span>
                </div>
                <input
                  type="range"
                  min={1.4}
                  max={2.4}
                  step={0.1}
                  value={config.lineHeight}
                  onChange={(e) => onUpdateConfig({ lineHeight: Number(e.target.value) })}
                  className="w-full accent-amber-600"
                />
              </div>

              {/* Paragraph Spacing */}
              <div>
                <div className="mb-2 flex items-center justify-between">
                  <span className="font-medium" style={{ color: theme.muted }}>
                    段间距
                  </span>
                  <span className="font-mono font-semibold">
                    {config.paragraphSpacing.toFixed(1)} em
                  </span>
                </div>
                <input
                  type="range"
                  min={0.4}
                  max={1.8}
                  step={0.1}
                  value={config.paragraphSpacing}
                  onChange={(e) => onUpdateConfig({ paragraphSpacing: Number(e.target.value) })}
                  className="w-full accent-amber-600"
                />
              </div>

              {/* Page Width */}
              <div>
                <div className="mb-2 flex items-center justify-between">
                  <span className="font-medium" style={{ color: theme.muted }}>
                    版心宽度
                  </span>
                  <span className="font-mono font-semibold">{config.pageWidth} px</span>
                </div>
                <input
                  type="range"
                  min={620}
                  max={1160}
                  step={20}
                  value={config.pageWidth}
                  onChange={(e) => onUpdateConfig({ pageWidth: Number(e.target.value) })}
                  className="w-full accent-amber-600"
                />
              </div>

              {/* Layout & Indent */}
              <div className="space-y-2.5">
                <p className="font-medium" style={{ color: theme.muted }}>
                  版式
                </p>
                <div className="grid grid-cols-2 gap-2">
                  <button
                    type="button"
                    onClick={() => onUpdateConfig({ layout: 'single' })}
                    className="inline-flex cursor-pointer items-center justify-center gap-1.5 rounded-xl border py-2 font-medium"
                    style={{
                      borderColor: config.layout === 'single' ? theme.accent : theme.border,
                      backgroundColor: config.layout === 'single' ? `${theme.accent}18` : 'transparent',
                    }}
                  >
                    <Square className="h-3.5 w-3.5" />
                    单栏沉浸
                  </button>
                  <button
                    type="button"
                    onClick={() => onUpdateConfig({ layout: 'dual', pageWidth: Math.max(config.pageWidth, 1020) })}
                    className="inline-flex cursor-pointer items-center justify-center gap-1.5 rounded-xl border py-2 font-medium"
                    style={{
                      borderColor: config.layout === 'dual' ? theme.accent : theme.border,
                      backgroundColor: config.layout === 'dual' ? `${theme.accent}18` : 'transparent',
                    }}
                  >
                    <Columns2 className="h-3.5 w-3.5" />
                    双栏书页
                  </button>
                </div>

                <label className="flex cursor-pointer items-center justify-between rounded-xl border px-3 py-2.5" style={{ borderColor: theme.border }}>
                  <span>段落首行缩进（2 字）</span>
                  <input
                    type="checkbox"
                    checked={config.textIndent}
                    onChange={(e) => onUpdateConfig({ textIndent: e.target.checked })}
                    className="h-4 w-4 accent-amber-600"
                  />
                </label>
              </div>

              {/* Keyboard Shortcuts Cheat Sheet */}
              <div
                className="rounded-xl border p-3 text-[11px] leading-relaxed"
                style={{ borderColor: theme.border, color: theme.muted }}
              >
                <div className="mb-1 font-medium" style={{ color: theme.text }}>
                  键盘快捷键
                </div>
                <div className="grid grid-cols-2 gap-y-1">
                  <span>← / → 切换章节</span>
                  <span>J / K 上下滚动</span>
                  <span>T 打开目录</span>
                  <span>S 排版设置</span>
                  <span>F 全屏沉浸</span>
                  <span>Esc 关闭面板</span>
                </div>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* Image Lightbox */}
      {lightboxSrc && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/85 p-6 backdrop-blur-sm"
          onClick={() => setLightboxSrc(null)}
        >
          <button
            type="button"
            onClick={() => setLightboxSrc(null)}
            className="absolute right-5 top-5 cursor-pointer rounded-full bg-white/15 p-2 text-white hover:bg-white/25"
          >
            <X className="h-5 w-5" />
          </button>
          <img
            src={lightboxSrc}
            alt="大图预览"
            onClick={(e) => e.stopPropagation()}
            className="max-h-[92vh] max-w-[92vw] rounded-lg object-contain shadow-2xl"
          />
        </div>
      )}
    </div>
  );
}

interface RailButtonProps {
  icon: React.ReactNode;
  label: string;
  active?: boolean;
  disabled?: boolean;
  accent: string;
  onClick: () => void;
}

function RailButton({ icon, label, active, disabled, accent, onClick }: RailButtonProps) {
  return (
    <button
      type="button"
      disabled={disabled}
      onClick={onClick}
      className="flex w-13 cursor-pointer flex-col items-center gap-1 rounded-xl py-2 text-[10px] transition-all hover:bg-black/5 dark:hover:bg-white/5 disabled:cursor-not-allowed disabled:opacity-30"
      style={{
        color: active ? accent : undefined,
        backgroundColor: active ? `${accent}18` : undefined,
      }}
    >
      {icon}
      <span>{label}</span>
    </button>
  );
}
