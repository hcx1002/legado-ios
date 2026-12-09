import { useMemo, useState } from 'react';
import {
  ArrowUpDown,
  BookOpen,
  Clock,
  LayoutGrid,
  List,
  RefreshCw,
  Search,
  Trash2,
  Upload,
  X,
} from 'lucide-react';
import {
  formatRelativeTime,
  getBookFormatBadge,
  getBookProgressPercent,
} from '../lib/themes';
import type { Book, ShelfFilter, ShelfSort, ShelfViewMode } from '../types/book';
import { BookCover } from './BookCover';

interface BookshelfViewProps {
  books: Book[];
  loading: boolean;
  isDark: boolean;
  filter: ShelfFilter;
  onFilterChange: (filter: ShelfFilter) => void;
  onRefresh: () => void;
  onOpenBook: (book: Book) => void;
  onDeleteBook: (book: Book) => Promise<void>;
  onGoUpload: () => void;
  onGoSearch: () => void;
}

const FILTER_TABS: { id: ShelfFilter; label: string }[] = [
  { id: 'all', label: '全部' },
  { id: 'recent', label: '最近在读' },
  { id: 'network', label: '网络追更' },
  { id: 'local', label: '本地书籍' },
  { id: 'comic', label: '漫画' },
];

export function BookshelfView({
  books,
  loading,
  isDark,
  filter,
  onFilterChange,
  onRefresh,
  onOpenBook,
  onDeleteBook,
  onGoUpload,
  onGoSearch,
}: BookshelfViewProps) {
  const [query, setQuery] = useState('');
  const [sort, setSort] = useState<ShelfSort>('recent');
  const [viewMode, setViewMode] = useState<ShelfViewMode>('grid');
  const [pendingDelete, setPendingDelete] = useState<Book | null>(null);
  const [deleting, setDeleting] = useState(false);

  const heroBook = useMemo(() => {
    const sorted = [...books].sort((a, b) => (b.durChapterTime || 0) - (a.durChapterTime || 0));
    return sorted[0] ?? null;
  }, [books]);

  const filteredBooks = useMemo(() => {
    const q = query.trim().toLowerCase();
    let list = books.filter((b) => {
      if (filter === 'recent' && (!b.durChapterTime || b.durChapterTime <= 0)) return false;
      if (filter === 'local' && b.origin !== 'local') return false;
      if (filter === 'network' && b.origin === 'local') return false;
      if (filter === 'comic' && b.type !== 2) return false;
      if (q) {
        const hay = `${b.name} ${b.author} ${b.originName} ${b.durChapterTitle ?? ''}`.toLowerCase();
        if (!hay.includes(q)) return false;
      }
      return true;
    });

    list = [...list].sort((a, b) => {
      if (sort === 'name') return a.name.localeCompare(b.name, 'zh-CN');
      if (sort === 'progress') return getBookProgressPercent(b) - getBookProgressPercent(a);
      if ((b.durChapterTime || 0) !== (a.durChapterTime || 0)) {
        return (b.durChapterTime || 0) - (a.durChapterTime || 0);
      }
      return a.name.localeCompare(b.name, 'zh-CN');
    });
    return list;
  }, [books, filter, query, sort]);

  const cardSurface = isDark
    ? 'bg-zinc-900/70 border-white/[0.07] hover:border-white/[0.16]'
    : 'bg-white/85 border-stone-200/80 hover:border-stone-300 shadow-[0_1px_2px_rgba(0,0,0,0.03)]';

  const subtleText = isDark ? 'text-zinc-400' : 'text-stone-500';

  const handleConfirmDelete = async () => {
    if (!pendingDelete) return;
    setDeleting(true);
    try {
      await onDeleteBook(pendingDelete);
      setPendingDelete(null);
    } finally {
      setDeleting(false);
    }
  };

  return (
    <div className="mx-auto w-full max-w-6xl px-5 py-6 sm:px-8 sm:py-8">
      {/* Hero Continue Reading Card */}
      {heroBook && !query.trim() && filter === 'all' && (
        <section
          className={`relative mb-8 overflow-hidden rounded-2xl border p-5 sm:p-6 transition-colors ${
            isDark
              ? 'border-white/[0.08] bg-gradient-to-br from-zinc-900 via-zinc-900/95 to-amber-950/25'
              : 'border-amber-900/[0.08] bg-gradient-to-br from-white via-[#FBF8F1] to-[#F3E9D8]/70 shadow-sm'
          }`}
        >
          <div className="flex flex-col gap-5 sm:flex-row sm:items-center">
            <button
              type="button"
              onClick={() => onOpenBook(heroBook)}
              className="group shrink-0 self-start transition-transform duration-200 hover:-translate-y-0.5"
            >
              <BookCover book={heroBook} size="lg" className="h-36 w-26 sm:h-40 sm:w-28" />
            </button>

            <div className="min-w-0 flex-1">
              <div className="mb-2 flex flex-wrap items-center gap-2">
                <span
                  className={`inline-flex items-center gap-1 rounded-full px-2.5 py-0.5 text-xs font-medium ${
                    isDark
                      ? 'bg-amber-500/15 text-amber-300'
                      : 'bg-amber-700/10 text-amber-800'
                  }`}
                >
                  <Clock className="h-3 w-3" />
                  继续阅读 · {formatRelativeTime(heroBook.durChapterTime)}
                </span>
                <span
                  className={`rounded-full px-2.5 py-0.5 text-xs ${
                    isDark ? 'bg-white/5 text-zinc-400' : 'bg-stone-900/5 text-stone-600'
                  }`}
                >
                  {getBookFormatBadge(heroBook)}
                </span>
              </div>

              <h2 className="font-serif-cn truncate text-xl font-bold tracking-tight sm:text-2xl">
                {heroBook.name}
              </h2>
              <p className={`mt-1 text-sm ${subtleText}`}>
                {heroBook.author || '佚名'}
                {heroBook.durChapterTitle ? ` · ${heroBook.durChapterTitle}` : ''}
              </p>

              {heroBook.intro && (
                <p className={`mt-2.5 line-clamp-2 max-w-2xl text-xs leading-relaxed ${subtleText}`}>
                  {heroBook.intro.replace(/\s+/g, ' ').trim()}
                </p>
              )}

              <div className="mt-4 flex flex-wrap items-center gap-4">
                <button
                  type="button"
                  onClick={() => onOpenBook(heroBook)}
                  className={`inline-flex cursor-pointer items-center gap-2 rounded-xl px-5 py-2.5 text-sm font-medium shadow-sm transition-all active:scale-[0.98] ${
                    isDark
                      ? 'bg-amber-500 text-zinc-950 hover:bg-amber-400'
                      : 'bg-stone-900 text-stone-50 hover:bg-stone-800'
                  }`}
                >
                  <BookOpen className="h-4 w-4" />
                  继续阅读
                </button>

                {heroBook.totalChapterNum > 0 && (
                  <div className="flex min-w-[180px] flex-1 max-w-xs flex-col gap-1">
                    <div className={`flex justify-between text-xs ${subtleText}`}>
                      <span>
                        第 {heroBook.durChapterIndex + 1} / {heroBook.totalChapterNum} 章
                      </span>
                      <span className="font-medium">{getBookProgressPercent(heroBook)}%</span>
                    </div>
                    <div
                      className={`h-1.5 w-full overflow-hidden rounded-full ${
                        isDark ? 'bg-white/10' : 'bg-stone-900/10'
                      }`}
                    >
                      <div
                        className={`h-full rounded-full transition-all ${
                          isDark ? 'bg-amber-400' : 'bg-amber-700'
                        }`}
                        style={{ width: `${getBookProgressPercent(heroBook)}%` }}
                      />
                    </div>
                  </div>
                )}
              </div>
            </div>
          </div>
        </section>
      )}

      {/* Toolbar: Filters + Search + Sort + View Mode */}
      <div className="mb-6 flex flex-col gap-3 lg:flex-row lg:items-center lg:justify-between">
        <div className="flex flex-wrap items-center gap-1.5">
          {FILTER_TABS.map((tab) => {
            const active = filter === tab.id;
            return (
              <button
                key={tab.id}
                type="button"
                onClick={() => onFilterChange(tab.id)}
                className={`cursor-pointer rounded-lg px-3 py-1.5 text-xs font-medium transition-colors ${
                  active
                    ? isDark
                      ? 'bg-amber-500/20 text-amber-300'
                      : 'bg-stone-900 text-white'
                    : isDark
                      ? 'text-zinc-400 hover:bg-white/5 hover:text-zinc-200'
                      : 'text-stone-600 hover:bg-stone-200/70 hover:text-stone-900'
                }`}
              >
                {tab.label}
              </button>
            );
          })}
        </div>

        <div className="flex flex-wrap items-center gap-2">
          <div className="relative flex-1 sm:w-56 sm:flex-initial">
            <Search className={`pointer-events-none absolute left-3 top-1/2 h-3.5 w-3.5 -translate-y-1/2 ${subtleText}`} />
            <input
              type="text"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              placeholder="筛选书名、作者..."
              className={`w-full rounded-xl border py-1.5 pl-8 pr-7 text-xs outline-none transition-colors ${
                isDark
                  ? 'border-white/10 bg-zinc-900/80 text-zinc-100 placeholder:text-zinc-500 focus:border-amber-500/50'
                  : 'border-stone-200 bg-white text-stone-800 placeholder:text-stone-400 focus:border-stone-400'
              }`}
            />
            {query && (
              <button
                type="button"
                onClick={() => setQuery('')}
                className={`absolute right-2 top-1/2 -translate-y-1/2 cursor-pointer ${subtleText}`}
              >
                <X className="h-3.5 w-3.5" />
              </button>
            )}
          </div>

          <div
            className={`inline-flex items-center gap-1 rounded-xl border px-2.5 py-1.5 text-xs ${
              isDark ? 'border-white/10 bg-zinc-900/80 text-zinc-300' : 'border-stone-200 bg-white text-stone-700'
            }`}
          >
            <ArrowUpDown className="h-3.5 w-3.5 opacity-60" />
            <select
              value={sort}
              onChange={(e) => setSort(e.target.value as ShelfSort)}
              className="cursor-pointer bg-transparent outline-none"
            >
              <option value="recent" className="text-black">最近阅读</option>
              <option value="name" className="text-black">书名排序</option>
              <option value="progress" className="text-black">阅读进度</option>
            </select>
          </div>

          <div
            className={`inline-flex rounded-xl border p-0.5 ${
              isDark ? 'border-white/10 bg-zinc-900/80' : 'border-stone-200 bg-white'
            }`}
          >
            <button
              type="button"
              onClick={() => setViewMode('grid')}
              title="网格视图"
              className={`cursor-pointer rounded-lg p-1.5 transition-colors ${
                viewMode === 'grid'
                  ? isDark
                    ? 'bg-white/10 text-white'
                    : 'bg-stone-100 text-stone-900'
                  : subtleText
              }`}
            >
              <LayoutGrid className="h-3.5 w-3.5" />
            </button>
            <button
              type="button"
              onClick={() => setViewMode('list')}
              title="列表视图"
              className={`cursor-pointer rounded-lg p-1.5 transition-colors ${
                viewMode === 'list'
                  ? isDark
                    ? 'bg-white/10 text-white'
                    : 'bg-stone-100 text-stone-900'
                  : subtleText
              }`}
            >
              <List className="h-3.5 w-3.5" />
            </button>
          </div>

          <button
            type="button"
            onClick={onRefresh}
            disabled={loading}
            title="刷新书架"
            className={`cursor-pointer rounded-xl border p-2 transition-colors ${
              isDark
                ? 'border-white/10 bg-zinc-900/80 text-zinc-300 hover:bg-zinc-800'
                : 'border-stone-200 bg-white text-stone-600 hover:bg-stone-100'
            }`}
          >
            <RefreshCw className={`h-3.5 w-3.5 ${loading ? 'animate-spin' : ''}`} />
          </button>
        </div>
      </div>

      {/* Empty State */}
      {!loading && filteredBooks.length === 0 ? (
        <div
          className={`flex flex-col items-center justify-center rounded-2xl border border-dashed py-20 text-center ${
            isDark ? 'border-white/10 bg-zinc-900/30' : 'border-stone-300 bg-white/50'
          }`}
        >
          <BookOpen className={`mb-3 h-10 w-10 opacity-35 ${subtleText}`} />
          <p className="text-sm font-medium">
            {books.length === 0 ? '书架还是空的' : '没有找到匹配的书籍'}
          </p>
          <p className={`mt-1 text-xs ${subtleText}`}>
            {books.length === 0
              ? '可以直接从电脑拖拽本地电子书，或者通过手机书源全网搜书'
              : '尝试清空搜索词或切换其他分类'}
          </p>
          {books.length === 0 && (
            <div className="mt-5 flex gap-3">
              <button
                type="button"
                onClick={onGoUpload}
                className={`inline-flex cursor-pointer items-center gap-1.5 rounded-xl px-4 py-2 text-xs font-medium ${
                  isDark ? 'bg-amber-500 text-zinc-950' : 'bg-stone-900 text-white'
                }`}
              >
                <Upload className="h-3.5 w-3.5" />
                Wi-Fi 传书
              </button>
              <button
                type="button"
                onClick={onGoSearch}
                className={`inline-flex cursor-pointer items-center gap-1.5 rounded-xl border px-4 py-2 text-xs font-medium ${
                  isDark ? 'border-white/15 text-zinc-200' : 'border-stone-300 text-stone-700'
                }`}
              >
                <Search className="h-3.5 w-3.5" />
                全网搜书
              </button>
            </div>
          )}
        </div>
      ) : viewMode === 'grid' ? (
        /* Grid View */
        <div className="grid grid-cols-2 gap-4 sm:grid-cols-3 md:grid-cols-4 lg:grid-cols-5 xl:grid-cols-6">
          {filteredBooks.map((book) => {
            const pct = getBookProgressPercent(book);
            return (
              <div
                key={book.bookUrl}
                onClick={() => onOpenBook(book)}
                className={`group relative flex cursor-pointer flex-col rounded-2xl border p-2.5 transition-all duration-200 hover:-translate-y-1 ${cardSurface}`}
              >
                <div className="relative aspect-[3/4] w-full">
                  <BookCover book={book} className="h-full w-full" />
                  <span className="absolute left-2 top-2 z-20 max-w-[75%] truncate rounded-md bg-black/55 px-1.5 py-0.5 text-[10px] font-medium text-white backdrop-blur-sm">
                    {getBookFormatBadge(book)}
                  </span>
                  <button
                    type="button"
                    title="移出书架"
                    onClick={(e) => {
                      e.stopPropagation();
                      setPendingDelete(book);
                    }}
                    className="absolute right-2 top-2 z-20 cursor-pointer rounded-lg bg-black/55 p-1.5 text-white opacity-0 backdrop-blur-sm transition-opacity hover:bg-red-600 group-hover:opacity-100"
                  >
                    <Trash2 className="h-3 w-3" />
                  </button>
                  {pct > 0 && (
                    <div className="absolute inset-x-1.5 bottom-1.5 z-20 overflow-hidden rounded-full bg-black/40 p-[1px] backdrop-blur-xs">
                      <div
                        className="h-1 rounded-full bg-amber-400"
                        style={{ width: `${pct}%` }}
                      />
                    </div>
                  )}
                </div>

                <div className="mt-2.5 flex flex-1 flex-col justify-between px-0.5">
                  <div>
                    <h3 className="line-clamp-2 text-[13px] font-semibold leading-snug">
                      {book.name}
                    </h3>
                    <p className={`mt-0.5 truncate text-[11px] ${subtleText}`}>
                      {book.author || '佚名'}
                    </p>
                  </div>
                  <div className={`mt-2 flex items-center justify-between text-[10px] ${subtleText}`}>
                    <span className="truncate max-w-[72%]">
                      {book.durChapterTitle || `第 ${book.durChapterIndex + 1} 章`}
                    </span>
                    {pct > 0 && <span>{pct}%</span>}
                  </div>
                </div>
              </div>
            );
          })}
        </div>
      ) : (
        /* List View */
        <div className="space-y-2.5">
          {filteredBooks.map((book) => {
            const pct = getBookProgressPercent(book);
            return (
              <div
                key={book.bookUrl}
                onClick={() => onOpenBook(book)}
                className={`group flex cursor-pointer items-center gap-4 rounded-2xl border p-3 transition-all ${cardSurface}`}
              >
                <BookCover book={book} size="sm" className="h-20 w-15 shrink-0" />
                <div className="min-w-0 flex-1">
                  <div className="flex items-center gap-2">
                    <h3 className="truncate text-sm font-semibold">{book.name}</h3>
                    <span
                      className={`shrink-0 rounded-md px-1.5 py-0.5 text-[10px] font-medium ${
                        isDark ? 'bg-white/8 text-zinc-300' : 'bg-stone-100 text-stone-600'
                      }`}
                    >
                      {getBookFormatBadge(book)}
                    </span>
                  </div>
                  <p className={`mt-0.5 truncate text-xs ${subtleText}`}>
                    {book.author || '佚名'} · {book.durChapterTitle || `第 ${book.durChapterIndex + 1} 章`}
                  </p>
                  {book.intro && (
                    <p className={`mt-1 line-clamp-1 text-xs opacity-80 ${subtleText}`}>
                      {book.intro.replace(/\s+/g, ' ').trim()}
                    </p>
                  )}
                </div>
                <div className="hidden shrink-0 flex-col items-end gap-1 sm:flex">
                  <span className={`text-xs ${subtleText}`}>
                    {formatRelativeTime(book.durChapterTime)}
                  </span>
                  {book.totalChapterNum > 0 && (
                    <span className={`text-[11px] font-medium ${isDark ? 'text-amber-400' : 'text-amber-700'}`}>
                      {book.durChapterIndex + 1} / {book.totalChapterNum} ({pct}%)
                    </span>
                  )}
                </div>
                <button
                  type="button"
                  title="移出书架"
                  onClick={(e) => {
                    e.stopPropagation();
                    setPendingDelete(book);
                  }}
                  className={`cursor-pointer rounded-lg p-2 opacity-60 transition-colors hover:bg-red-500/15 hover:text-red-500 hover:opacity-100 ${subtleText}`}
                >
                  <Trash2 className="h-4 w-4" />
                </button>
              </div>
            );
          })}
        </div>
      )}

      {/* Delete confirmation modal */}
      {pendingDelete && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/50 p-4 backdrop-blur-xs"
          onClick={() => !deleting && setPendingDelete(null)}
        >
          <div
            onClick={(e) => e.stopPropagation()}
            className={`w-full max-w-sm rounded-2xl border p-6 shadow-2xl ${
              isDark ? 'border-white/10 bg-zinc-900 text-zinc-100' : 'border-stone-200 bg-white text-stone-900'
            }`}
          >
            <h3 className="text-base font-semibold">移出书架</h3>
            <p className={`mt-2 text-sm leading-relaxed ${subtleText}`}>
              确定将《{pendingDelete.name}》从手机与桌面书架中移除吗？
            </p>
            <div className="mt-5 flex justify-end gap-2.5">
              <button
                type="button"
                disabled={deleting}
                onClick={() => setPendingDelete(null)}
                className={`cursor-pointer rounded-xl px-4 py-2 text-xs font-medium ${
                  isDark ? 'bg-white/10 text-zinc-200 hover:bg-white/15' : 'bg-stone-100 text-stone-700 hover:bg-stone-200'
                }`}
              >
                取消
              </button>
              <button
                type="button"
                disabled={deleting}
                onClick={handleConfirmDelete}
                className="cursor-pointer rounded-xl bg-red-600 px-4 py-2 text-xs font-medium text-white hover:bg-red-500 disabled:opacity-50"
              >
                {deleting ? '移除中...' : '确认移除'}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
