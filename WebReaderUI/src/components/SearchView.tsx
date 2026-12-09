import { FormEvent, useState } from 'react';
import { BookOpen, Check, Loader2, Plus, Search, Sparkles, X } from 'lucide-react';
import { addBookToShelf, searchBooks } from '../lib/api';
import type { Book, SearchResultBook } from '../types/book';
import { BookCover } from './BookCover';

interface SearchViewProps {
  shelfBooks: Book[];
  isDark: boolean;
  onShelfUpdated: () => Promise<Book[]>;
  onOpenBook: (book: Book) => void;
  onToast: (message: string) => void;
}

const HISTORY_KEY = 'legado_web_search_history';

function loadHistory(): string[] {
  try {
    const raw = localStorage.getItem(HISTORY_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? parsed.slice(0, 12) : [];
  } catch {
    return [];
  }
}

export function SearchView({
  shelfBooks,
  isDark,
  onShelfUpdated,
  onOpenBook,
  onToast,
}: SearchViewProps) {
  const [keyword, setKeyword] = useState('');
  const [history, setHistory] = useState<string[]>(loadHistory);
  const [results, setResults] = useState<SearchResultBook[]>([]);
  const [searching, setSearching] = useState(false);
  const [searchedKey, setSearchedKey] = useState('');
  const [error, setError] = useState('');
  const [addingURL, setAddingURL] = useState<string | null>(null);

  const shelfSet = new Set(shelfBooks.map((b) => b.bookUrl));
  const subtleText = isDark ? 'text-zinc-400' : 'text-stone-500';

  const runSearch = async (term: string) => {
    const clean = term.trim();
    if (!clean) return;
    setKeyword(clean);
    setSearching(true);
    setError('');
    setSearchedKey(clean);

    const nextHistory = [clean, ...history.filter((h) => h !== clean)].slice(0, 12);
    setHistory(nextHistory);
    try {
      localStorage.setItem(HISTORY_KEY, JSON.stringify(nextHistory));
    } catch {
      // ignore storage quota
    }

    try {
      const list = await searchBooks(clean);
      setResults(list);
    } catch (err) {
      setResults([]);
      setError(err instanceof Error ? err.message : '搜索失败');
    } finally {
      setSearching(false);
    }
  };

  const handleSubmit = (e: FormEvent) => {
    e.preventDefault();
    void runSearch(keyword);
  };

  const handleAdd = async (item: SearchResultBook, openAfter = false) => {
    setAddingURL(item.bookUrl);
    try {
      await addBookToShelf(item);
      const latestShelf = await onShelfUpdated();
      onToast(`已将《${item.name}》加入书架`);
      if (openAfter) {
        const found = latestShelf.find((b) => b.bookUrl === item.bookUrl);
        if (found) onOpenBook(found);
      }
    } catch (err) {
      onToast(err instanceof Error ? err.message : '加入书架失败');
    } finally {
      setAddingURL(null);
    }
  };

  const clearHistory = () => {
    setHistory([]);
    try {
      localStorage.removeItem(HISTORY_KEY);
    } catch {
      // ignore
    }
  };

  return (
    <div className="mx-auto w-full max-w-5xl px-5 py-6 sm:px-8 sm:py-8">
      <div className="mb-6">
        <h1 className="font-serif-cn text-2xl font-bold tracking-tight">全网搜书</h1>
        <p className={`mt-1 text-xs ${subtleText}`}>
          直接调用手机端已启用的书源并发搜索，支持一键入架并在电脑同步阅读
        </p>
      </div>

      {/* Search Form */}
      <form onSubmit={handleSubmit} className="mb-5 flex gap-2.5">
        <div className="relative flex-1">
          <Search className={`pointer-events-none absolute left-3.5 top-1/2 h-4 w-4 -translate-y-1/2 ${subtleText}`} />
          <input
            type="text"
            value={keyword}
            onChange={(e) => setKeyword(e.target.value)}
            placeholder="输入书名或作者名，回车搜索..."
            className={`w-full rounded-2xl border py-3 pl-10 pr-9 text-sm outline-none transition-colors ${
              isDark
                ? 'border-white/10 bg-zinc-900 text-zinc-100 placeholder:text-zinc-500 focus:border-amber-500/60'
                : 'border-stone-200 bg-white text-stone-900 placeholder:text-stone-400 shadow-xs focus:border-stone-400'
            }`}
          />
          {keyword && (
            <button
              type="button"
              onClick={() => setKeyword('')}
              className={`absolute right-3 top-1/2 -translate-y-1/2 cursor-pointer ${subtleText}`}
            >
              <X className="h-4 w-4" />
            </button>
          )}
        </div>
        <button
          type="submit"
          disabled={searching || !keyword.trim()}
          className={`inline-flex cursor-pointer items-center gap-2 rounded-2xl px-6 py-3 text-sm font-medium transition-all disabled:opacity-50 ${
            isDark
              ? 'bg-amber-500 text-zinc-950 hover:bg-amber-400'
              : 'bg-stone-900 text-white hover:bg-stone-800'
          }`}
        >
          {searching ? <Loader2 className="h-4 w-4 animate-spin" /> : <Search className="h-4 w-4" />}
          {searching ? '搜索中...' : '搜索'}
        </button>
      </form>

      {/* History Chips */}
      {history.length > 0 && (
        <div className="mb-6 flex flex-wrap items-center gap-2">
          <span className={`text-xs ${subtleText}`}>最近搜索：</span>
          {history.map((term) => (
            <button
              key={term}
              type="button"
              onClick={() => void runSearch(term)}
              className={`cursor-pointer rounded-full border px-3 py-1 text-xs transition-colors ${
                isDark
                  ? 'border-white/10 bg-zinc-900 text-zinc-300 hover:border-amber-500/40 hover:text-amber-300'
                  : 'border-stone-200 bg-white text-stone-600 hover:border-stone-400 hover:text-stone-900'
              }`}
            >
              {term}
            </button>
          ))}
          <button
            type="button"
            onClick={clearHistory}
            className={`cursor-pointer text-xs hover:underline ${subtleText}`}
          >
            清空
          </button>
        </div>
      )}

      {error && (
        <div className="mb-6 rounded-2xl border border-red-500/30 bg-red-500/10 px-4 py-3 text-sm text-red-500">
          {error}
        </div>
      )}

      {searching && (
        <div className={`flex flex-col items-center justify-center py-20 ${subtleText}`}>
          <Loader2 className="mb-3 h-8 w-8 animate-spin text-amber-500" />
          <p className="text-sm">正在并发请求手机端书源，请稍候...</p>
        </div>
      )}

      {!searching && searchedKey && results.length === 0 && !error && (
        <div className={`py-20 text-center text-sm ${subtleText}`}>
          未搜索到与「{searchedKey}」相关的书籍
        </div>
      )}

      {!searching && !searchedKey && (
        <div
          className={`flex flex-col items-center justify-center rounded-2xl border border-dashed py-16 text-center ${
            isDark ? 'border-white/10 bg-zinc-900/30' : 'border-stone-300 bg-white/50'
          }`}
        >
          <Sparkles className="mb-2.5 h-8 w-8 text-amber-500/70" />
          <p className="text-sm font-medium">输入书名或作者开始探索</p>
          <p className={`mt-1 text-xs ${subtleText}`}>
            搜索结果来自手机端已启用的前 24 个书源，入架后手机端也会同步出现
          </p>
        </div>
      )}

      {!searching && results.length > 0 && (
        <div className="grid grid-cols-1 gap-3.5 md:grid-cols-2">
          {results.map((item) => {
            const onShelf = shelfSet.has(item.bookUrl);
            const isBusy = addingURL === item.bookUrl;
            const shelfMatch = shelfBooks.find((b) => b.bookUrl === item.bookUrl);

            return (
              <div
                key={`${item.origin}-${item.bookUrl}`}
                className={`flex gap-4 rounded-2xl border p-3.5 transition-colors ${
                  isDark
                    ? 'border-white/[0.08] bg-zinc-900/75 hover:border-white/15'
                    : 'border-stone-200/80 bg-white/90 shadow-xs hover:border-stone-300'
                }`}
              >
                <BookCover
                  book={{
                    bookUrl: item.bookUrl,
                    name: item.name,
                    author: item.author,
                    coverUrl: item.coverUrl,
                    customCoverUrl: null,
                  }}
                  size="sm"
                  className="h-28 w-20 shrink-0"
                />

                <div className="flex min-w-0 flex-1 flex-col justify-between">
                  <div>
                    <div className="flex items-start justify-between gap-2">
                      <h3 className="line-clamp-1 text-sm font-semibold">{item.name}</h3>
                      <span
                        className={`shrink-0 rounded-md px-1.5 py-0.5 text-[10px] font-medium ${
                          isDark ? 'bg-amber-500/15 text-amber-300' : 'bg-amber-700/10 text-amber-800'
                        }`}
                      >
                        {item.originName}
                      </span>
                    </div>
                    <p className={`mt-0.5 truncate text-xs ${subtleText}`}>
                      {item.author || '佚名'}
                      {item.kind ? ` · ${item.kind}` : ''}
                      {item.wordCount ? ` · ${item.wordCount}` : ''}
                    </p>
                    {item.intro && (
                      <p className={`mt-1.5 line-clamp-2 text-xs leading-relaxed opacity-85 ${subtleText}`}>
                        {item.intro.replace(/\s+/g, ' ').trim()}
                      </p>
                    )}
                    {item.latestChapterTitle && (
                      <p className={`mt-1 truncate text-[11px] ${subtleText}`}>
                        最新：{item.latestChapterTitle}
                      </p>
                    )}
                  </div>

                  <div className="mt-2.5 flex items-center gap-2">
                    {onShelf && shelfMatch ? (
                      <>
                        <span className="inline-flex items-center gap-1 rounded-lg bg-emerald-500/15 px-2.5 py-1 text-xs font-medium text-emerald-500">
                          <Check className="h-3.5 w-3.5" />
                          已在书架
                        </span>
                        <button
                          type="button"
                          onClick={() => onOpenBook(shelfMatch)}
                          className={`inline-flex cursor-pointer items-center gap-1 rounded-lg px-3 py-1 text-xs font-medium ${
                            isDark
                              ? 'bg-white/10 text-zinc-100 hover:bg-white/15'
                              : 'bg-stone-900 text-white hover:bg-stone-800'
                          }`}
                        >
                          <BookOpen className="h-3.5 w-3.5" />
                          阅读
                        </button>
                      </>
                    ) : (
                      <>
                        <button
                          type="button"
                          disabled={isBusy}
                          onClick={() => void handleAdd(item, false)}
                          className={`inline-flex cursor-pointer items-center gap-1 rounded-lg border px-3 py-1 text-xs font-medium transition-colors disabled:opacity-50 ${
                            isDark
                              ? 'border-white/15 text-zinc-200 hover:bg-white/10'
                              : 'border-stone-300 text-stone-700 hover:bg-stone-100'
                          }`}
                        >
                          {isBusy ? <Loader2 className="h-3.5 w-3.5 animate-spin" /> : <Plus className="h-3.5 w-3.5" />}
                          加入书架
                        </button>
                        <button
                          type="button"
                          disabled={isBusy}
                          onClick={() => void handleAdd(item, true)}
                          className={`inline-flex cursor-pointer items-center gap-1 rounded-lg px-3 py-1 text-xs font-medium transition-colors disabled:opacity-50 ${
                            isDark
                              ? 'bg-amber-500 text-zinc-950 hover:bg-amber-400'
                              : 'bg-stone-900 text-white hover:bg-stone-800'
                          }`}
                        >
                          <BookOpen className="h-3.5 w-3.5" />
                          立即阅读
                        </button>
                      </>
                    )}
                  </div>
                </div>
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}
