import { DragEvent, useRef, useState } from 'react';
import {
  AlertCircle,
  CheckCircle2,
  FileText,
  Loader2,
  UploadCloud,
} from 'lucide-react';
import { uploadLocalBook } from '../lib/api';

interface UploadViewProps {
  isDark: boolean;
  onUploaded: () => Promise<void>;
  onGoShelf: () => void;
}

interface UploadItem {
  id: string;
  name: string;
  size: number;
  status: 'pending' | 'uploading' | 'done' | 'error';
  message?: string;
}

function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(2)} MB`;
}

export function UploadView({ isDark, onUploaded, onGoShelf }: UploadViewProps) {
  const inputRef = useRef<HTMLInputElement | null>(null);
  const [dragging, setDragging] = useState(false);
  const [items, setItems] = useState<UploadItem[]>([]);
  const subtleText = isDark ? 'text-zinc-400' : 'text-stone-500';

  const processFiles = async (fileList: FileList | File[]) => {
    const files = Array.from(fileList);
    if (files.length === 0) return;

    const entries: UploadItem[] = files.map((file, idx) => ({
      id: `${Date.now()}-${idx}-${file.name}`,
      name: file.name,
      size: file.size,
      status: 'pending',
    }));
    setItems((prev) => [...entries, ...prev]);

    let anySucceeded = false;
    for (let i = 0; i < files.length; i += 1) {
      const file = files[i];
      const entryId = entries[i].id;
      setItems((prev) =>
        prev.map((it) => (it.id === entryId ? { ...it, status: 'uploading' } : it)),
      );
      try {
        const res = await uploadLocalBook(file);
        anySucceeded = true;
        setItems((prev) =>
          prev.map((it) =>
            it.id === entryId
              ? {
                  ...it,
                  status: 'done',
                  message: `已入架（${res.imported} 本）：${res.names.join('、')}`,
                }
              : it,
          ),
        );
      } catch (err) {
        setItems((prev) =>
          prev.map((it) =>
            it.id === entryId
              ? {
                  ...it,
                  status: 'error',
                  message: err instanceof Error ? err.message : '上传失败',
                }
              : it,
          ),
        );
      }
    }

    if (anySucceeded) {
      await onUploaded();
    }
  };

  const handleDrop = (e: DragEvent<HTMLDivElement>) => {
    e.preventDefault();
    setDragging(false);
    if (e.dataTransfer.files?.length) {
      void processFiles(e.dataTransfer.files);
    }
  };

  return (
    <div className="mx-auto w-full max-w-3xl px-5 py-6 sm:px-8 sm:py-8">
      <div className="mb-6">
        <h1 className="font-serif-cn text-2xl font-bold tracking-tight">Wi-Fi 传书</h1>
        <p className={`mt-1 text-xs ${subtleText}`}>
          将电脑上的电子书或漫画直接传送到手机书架，支持批量拖拽上传
        </p>
      </div>

      {/* Dropzone */}
      <div
        onDragOver={(e) => {
          e.preventDefault();
          setDragging(true);
        }}
        onDragLeave={() => setDragging(false)}
        onDrop={handleDrop}
        onClick={() => inputRef.current?.click()}
        className={`flex cursor-pointer flex-col items-center justify-center rounded-3xl border-2 border-dashed px-6 py-16 text-center transition-all ${
          dragging
            ? isDark
              ? 'border-amber-400 bg-amber-500/10'
              : 'border-amber-700 bg-amber-50'
            : isDark
              ? 'border-white/15 bg-zinc-900/60 hover:border-white/25 hover:bg-zinc-900'
              : 'border-stone-300 bg-white/80 hover:border-stone-400 hover:bg-white'
        }`}
      >
        <div
          className={`mb-4 flex h-14 w-14 items-center justify-center rounded-2xl ${
            isDark ? 'bg-amber-500/15 text-amber-400' : 'bg-amber-700/10 text-amber-800'
          }`}
        >
          <UploadCloud className="h-7 w-7" />
        </div>
        <p className="text-base font-semibold">点击选择文件，或将电子书拖到这里</p>
        <p className={`mt-1.5 text-xs ${subtleText}`}>
          支持 TXT、EPUB、PDF、CBZ 漫画包，以及内含多本电子书的 ZIP 压缩包
        </p>
        <div className="mt-4 flex flex-wrap justify-center gap-1.5">
          {['.txt', '.epub', '.pdf', '.cbz', '.zip'].map((ext) => (
            <span
              key={ext}
              className={`rounded-md px-2 py-0.5 text-[11px] font-mono ${
                isDark ? 'bg-white/8 text-zinc-300' : 'bg-stone-100 text-stone-600'
              }`}
            >
              {ext}
            </span>
          ))}
        </div>
        <input
          ref={inputRef}
          type="file"
          multiple
          accept=".txt,.epub,.pdf,.cbz,.zip"
          className="hidden"
          onChange={(e) => {
            if (e.target.files?.length) {
              void processFiles(e.target.files);
              e.target.value = '';
            }
          }}
        />
      </div>

      {/* Upload Queue */}
      {items.length > 0 && (
        <div className="mt-7">
          <div className="mb-3 flex items-center justify-between">
            <h2 className="text-sm font-semibold">传输记录 ({items.length})</h2>
            <button
              type="button"
              onClick={onGoShelf}
              className={`cursor-pointer text-xs font-medium hover:underline ${
                isDark ? 'text-amber-400' : 'text-amber-800'
              }`}
            >
              返回书架查看 →
            </button>
          </div>

          <div className="space-y-2">
            {items.map((item) => (
              <div
                key={item.id}
                className={`flex items-center gap-3 rounded-2xl border px-4 py-3 ${
                  isDark ? 'border-white/8 bg-zinc-900/75' : 'border-stone-200 bg-white'
                }`}
              >
                <FileText className={`h-5 w-5 shrink-0 ${subtleText}`} />
                <div className="min-w-0 flex-1">
                  <div className="flex items-center gap-2">
                    <span className="truncate text-sm font-medium">{item.name}</span>
                    <span className={`shrink-0 text-xs ${subtleText}`}>
                      {formatBytes(item.size)}
                    </span>
                  </div>
                  {item.message && (
                    <p
                      className={`mt-0.5 text-xs ${
                        item.status === 'error' ? 'text-red-500' : subtleText
                      }`}
                    >
                      {item.message}
                    </p>
                  )}
                </div>
                <div className="shrink-0">
                  {item.status === 'uploading' && (
                    <Loader2 className="h-4 w-4 animate-spin text-amber-500" />
                  )}
                  {item.status === 'done' && (
                    <CheckCircle2 className="h-4 w-4 text-emerald-500" />
                  )}
                  {item.status === 'error' && (
                    <AlertCircle className="h-4 w-4 text-red-500" />
                  )}
                </div>
              </div>
            ))}
          </div>
        </div>
      )}
    </div>
  );
}
