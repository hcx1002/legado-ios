import type { Book, FontFamilyId, ThemeId } from '../types/book';

export interface ReaderThemeSpec {
  id: ThemeId;
  label: string;
  isDark: boolean;
  pageBg: string;
  canvasBg: string;
  panelBg: string;
  text: string;
  muted: string;
  border: string;
  accent: string;
  swatchBg: string;
  swatchRing: string;
}

export const READER_THEMES: Record<ThemeId, ReaderThemeSpec> = {
  paper: {
    id: 'paper',
    label: '羊皮纸',
    isDark: false,
    pageBg: '#F1ECE1',
    canvasBg: '#F9F6EE',
    panelBg: '#FBF9F4',
    text: '#2C241B',
    muted: '#7B6F5F',
    border: 'rgba(90, 72, 48, 0.12)',
    accent: '#9A6324',
    swatchBg: '#F6EFE0',
    swatchRing: '#C29D6B',
  },
  light: {
    id: 'light',
    label: '素白',
    isDark: false,
    pageBg: '#F4F5F7',
    canvasBg: '#FFFFFF',
    panelBg: '#FFFFFF',
    text: '#1D1D1F',
    muted: '#6E6E73',
    border: 'rgba(0, 0, 0, 0.08)',
    accent: '#2563EB',
    swatchBg: '#FFFFFF',
    swatchRing: '#CBD5E1',
  },
  sage: {
    id: 'sage',
    label: '松烟绿',
    isDark: false,
    pageBg: '#DCE8DB',
    canvasBg: '#EAF2E8',
    panelBg: '#EFF6EE',
    text: '#1F2F22',
    muted: '#59705D',
    border: 'rgba(31, 65, 38, 0.12)',
    accent: '#2F6F4E',
    swatchBg: '#E4EFE2',
    swatchRing: '#8DB393',
  },
  slate: {
    id: 'slate',
    label: '深灰夜读',
    isDark: true,
    pageBg: '#141517',
    canvasBg: '#1D1E22',
    panelBg: '#23252A',
    text: '#D8D6D0',
    muted: '#8F929B',
    border: 'rgba(255, 255, 255, 0.08)',
    accent: '#D99B52',
    swatchBg: '#24262B',
    swatchRing: '#525661',
  },
  oled: {
    id: 'oled',
    label: '纯黑墨水',
    isDark: true,
    pageBg: '#060607',
    canvasBg: '#0E0F11',
    panelBg: '#141518',
    text: '#BFBDB7',
    muted: '#747780',
    border: 'rgba(255, 255, 255, 0.08)',
    accent: '#C98F49',
    swatchBg: '#0D0E10',
    swatchRing: '#3F424A',
  },
};

export const FONT_OPTIONS: { id: FontFamilyId; label: string; sample: string; className: string }[] = [
  { id: 'serif', label: '宋体', sample: '书卷明晰', className: 'font-serif-cn' },
  { id: 'sans', label: '黑体', sample: '现代清晰', className: '' },
  { id: 'kaiti', label: '楷体', sample: '手写雅韵', className: 'font-kaiti-cn' },
  { id: 'rounded', label: '圆体', sample: '柔和轻盈', className: 'font-rounded-cn' },
];

const COVER_PALETTES: [string, string, string][] = [
  ['#334155', '#1E293B', '#F8FAFC'],
  ['#4C3A2B', '#2E2219', '#F5E9DA'],
  ['#2A4747', '#192E2E', '#E6F4F1'],
  ['#4A334D', '#2D1D30', '#F5EBF7'],
  ['#5C342B', '#3A1E18', '#FBECE8'],
  ['#2E3E5C', '#1B273D', '#E8F0FC'],
  ['#3B4C35', '#233020', '#ECF4E9'],
  ['#574429', '#382B18', '#FBF3E4'],
];

export function getBookCoverPalette(title: string): [string, string, string] {
  let hash = 0;
  for (let i = 0; i < title.length; i += 1) {
    hash = (hash * 31 + title.charCodeAt(i)) >>> 0;
  }
  return COVER_PALETTES[hash % COVER_PALETTES.length];
}

export function getBookFormatBadge(book: Book): string {
  if (book.type === 2) return '漫画';
  if (book.type === 1) return '听书';
  if (book.origin === 'local') {
    const lower = book.bookUrl.toLowerCase();
    if (lower.endsWith('.epub')) return 'EPUB';
    if (lower.endsWith('.pdf')) return 'PDF';
    if (lower.endsWith('.cbz') || lower.endsWith('.zip')) return 'CBZ';
    return 'TXT';
  }
  return book.originName || '网络';
}

export function getBookProgressPercent(book: Book): number {
  if (!book.totalChapterNum || book.totalChapterNum <= 0) return 0;
  const pct = Math.round(((book.durChapterIndex + 1) / book.totalChapterNum) * 100);
  return Math.max(1, Math.min(100, pct));
}

export function formatRelativeTime(ms?: number): string {
  if (!ms || ms <= 0) return '尚未阅读';
  const diff = Date.now() - ms;
  if (diff < 60_000) return '刚刚读过';
  if (diff < 3_600_000) return `${Math.floor(diff / 60_000)} 分钟前`;
  if (diff < 86_400_000) return `${Math.floor(diff / 3_600_000)} 小时前`;
  if (diff < 86_400_000 * 7) return `${Math.floor(diff / 86_400_000)} 天前`;
  const d = new Date(ms);
  return `${d.getMonth() + 1}月${d.getDate()}日`;
}
