import { useState } from 'react';
import { getCoverURL } from '../lib/api';
import { getBookCoverPalette } from '../lib/themes';
import type { Book } from '../types/book';

interface BookCoverProps {
  book: Pick<Book, 'bookUrl' | 'name' | 'author' | 'coverUrl' | 'customCoverUrl'>;
  className?: string;
  size?: 'sm' | 'md' | 'lg';
}

export function BookCover({ book, className = '', size = 'md' }: BookCoverProps) {
  const [failed, setFailed] = useState(false);
  const [loaded, setLoaded] = useState(false);
  const coverUrl = getCoverURL(book);
  const [from, to, ink] = getBookCoverPalette(book.name || '书');

  const titleClass =
    size === 'sm'
      ? 'text-[11px] leading-snug'
      : size === 'lg'
        ? 'text-base leading-snug'
        : 'text-sm leading-snug';

  return (
    <div
      className={`relative overflow-hidden rounded-lg select-none book-cover-shadow ${className}`}
      style={{
        background: `linear-gradient(155deg, ${from} 0%, ${to} 100%)`,
      }}
    >
      {/* Subtle paper spine highlight */}
      <div
        className="pointer-events-none absolute inset-y-0 left-0 z-10 w-2.5"
        style={{
          background:
            'linear-gradient(90deg, rgba(255,255,255,0.22) 0%, rgba(0,0,0,0.16) 55%, rgba(255,255,255,0.06) 100%)',
        }}
      />

      {/* Editorial typographic fallback */}
      <div
        className="flex h-full w-full flex-col justify-between p-3 pl-4"
        style={{ color: ink }}
      >
        <div className="border-b border-white/15 pb-1.5">
          <div className={`font-serif-cn font-semibold line-clamp-3 tracking-wide ${titleClass}`}>
            {book.name}
          </div>
        </div>
        <div className="flex items-end justify-between gap-1 opacity-75">
          <span className="truncate text-[10px] tracking-wider">
            {book.author || '佚名'}
          </span>
        </div>
      </div>

      {/* Actual cover image overlaid smoothly */}
      {coverUrl && !failed && (
        <img
          src={coverUrl}
          alt={book.name}
          loading="lazy"
          onLoad={() => setLoaded(true)}
          onError={() => setFailed(true)}
          className={`absolute inset-0 h-full w-full object-cover transition-opacity duration-300 ${
            loaded ? 'opacity-100' : 'opacity-0'
          }`}
        />
      )}
    </div>
  );
}
