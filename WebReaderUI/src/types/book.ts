export interface Book {
  bookUrl: string;
  tocUrl?: string;
  origin: string;
  originName: string;
  name: string;
  author: string;
  kind?: string | null;
  customTag?: string | null;
  coverUrl?: string | null;
  customCoverUrl?: string | null;
  intro?: string | null;
  customIntro?: string | null;
  type: number; // 0 = text, 1 = audio, 2 = comic/image
  group?: number;
  latestChapterTitle?: string | null;
  latestChapterTime?: number;
  totalChapterNum: number;
  durChapterTitle?: string | null;
  durChapterIndex: number;
  durChapterPos: number;
  durChapterTime: number;
  wordCount?: string | null;
}

export interface Chapter {
  url: string;
  title: string;
  bookUrl: string;
  index: number;
  isVolume?: boolean;
  isVip?: boolean;
  isPay?: boolean;
  tag?: string | null;
}

export interface SearchResultBook {
  bookUrl: string;
  name: string;
  author: string;
  origin: string;
  originName: string;
  coverUrl?: string | null;
  intro?: string | null;
  kind?: string | null;
  wordCount?: string | null;
  latestChapterTitle?: string | null;
  type: number;
}

export type ThemeId = 'paper' | 'light' | 'sage' | 'slate' | 'oled';
export type FontFamilyId = 'sans' | 'serif' | 'kaiti' | 'rounded';
export type LayoutMode = 'single' | 'dual';

export interface ReadConfig {
  theme: ThemeId;
  fontFamily: FontFamilyId;
  fontSize: number;
  lineHeight: number;
  paragraphSpacing: number;
  pageWidth: number;
  textIndent: boolean;
  layout: LayoutMode;
  uiMode: 'light' | 'paper' | 'dark';
}

export const DEFAULT_READ_CONFIG: ReadConfig = {
  theme: 'paper',
  fontFamily: 'serif',
  fontSize: 19,
  lineHeight: 1.9,
  paragraphSpacing: 0.9,
  pageWidth: 780,
  textIndent: true,
  layout: 'single',
  uiMode: 'paper',
};

export type AppSection = 'shelf' | 'search' | 'upload';
export type ShelfFilter = 'all' | 'recent' | 'local' | 'network' | 'comic';
export type ShelfSort = 'recent' | 'name' | 'progress';
export type ShelfViewMode = 'grid' | 'list';
