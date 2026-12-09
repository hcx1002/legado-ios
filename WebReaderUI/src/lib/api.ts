import type { Book, Chapter, ReadConfig, SearchResultBook } from '../types/book';

interface ReturnData<T> {
  isSuccess: boolean;
  errorMsg?: string;
  data: T;
}

async function requestJSON<T>(url: string, init?: RequestInit): Promise<T> {
  const res = await fetch(url, init);
  const json = (await res.json()) as ReturnData<T>;
  if (!json.isSuccess) {
    throw new Error(json.errorMsg || `请求失败 (${res.status})`);
  }
  return json.data;
}

export function getCoverURL(book: Pick<Book, 'bookUrl' | 'coverUrl' | 'customCoverUrl'>): string | null {
  const path = book.customCoverUrl || book.coverUrl || '';
  if (!path && !book.bookUrl.startsWith('file://')) return null;
  return `/cover?url=${encodeURIComponent(book.bookUrl)}&path=${encodeURIComponent(path)}`;
}

export function getImageProxyURL(bookUrl: string, path: string): string {
  return `/image?url=${encodeURIComponent(bookUrl)}&path=${encodeURIComponent(path)}`;
}

export async function fetchBookshelf(): Promise<Book[]> {
  return requestJSON<Book[]>('/getBookshelf');
}

export async function fetchChapterList(bookUrl: string, forceRefresh = false): Promise<Chapter[]> {
  const endpoint = forceRefresh ? '/refreshToc' : '/getChapterList';
  return requestJSON<Chapter[]>(`${endpoint}?url=${encodeURIComponent(bookUrl)}`);
}

export async function fetchBookContent(bookUrl: string, index: number): Promise<string> {
  return requestJSON<string>(`/getBookContent?url=${encodeURIComponent(bookUrl)}&index=${index}`);
}

export async function saveBookProgress(payload: {
  bookUrl: string;
  name: string;
  author: string;
  durChapterIndex: number;
  durChapterPos: number;
  durChapterTitle: string;
  durChapterTime?: number;
}): Promise<void> {
  await requestJSON<string>('/saveBookProgress', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      ...payload,
      durChapterTime: payload.durChapterTime ?? Date.now(),
    }),
  });
}

export async function fetchReadConfig(): Promise<Partial<ReadConfig> | null> {
  try {
    const raw = await requestJSON<string>('/getReadConfig');
    if (!raw) return null;
    return JSON.parse(raw) as Partial<ReadConfig>;
  } catch {
    return null;
  }
}

export async function saveReadConfig(config: ReadConfig): Promise<void> {
  await requestJSON<string>('/saveReadConfig', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(config),
  });
}

export async function searchBooks(keyword: string): Promise<SearchResultBook[]> {
  return requestJSON<SearchResultBook[]>(`/searchBook?key=${encodeURIComponent(keyword)}`);
}

export async function addBookToShelf(item: SearchResultBook): Promise<void> {
  const payload = {
    bookUrl: item.bookUrl,
    tocUrl: '',
    origin: item.origin,
    originName: item.originName,
    name: item.name,
    author: item.author,
    kind: item.kind ?? null,
    coverUrl: item.coverUrl ?? null,
    intro: item.intro ?? null,
    type: item.type ?? 0,
    latestChapterTitle: item.latestChapterTitle ?? null,
    totalChapterNum: 0,
    durChapterIndex: 0,
    durChapterPos: 0,
    durChapterTime: Date.now(),
    wordCount: item.wordCount ?? null,
  };
  await requestJSON<string>('/saveBook', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(payload),
  });
}

export async function deleteBookFromShelf(book: Pick<Book, 'bookUrl' | 'name' | 'author'>): Promise<void> {
  await requestJSON<string>('/deleteBook', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      bookUrl: book.bookUrl,
      name: book.name,
      author: book.author,
    }),
  });
}

export async function uploadLocalBook(file: File): Promise<{ imported: number; names: string[] }> {
  const form = new FormData();
  form.append('fileName', file.name);
  form.append('fileData', file, file.name);
  return requestJSON<{ imported: number; names: string[] }>('/addLocalBook', {
    method: 'POST',
    body: form,
  });
}
