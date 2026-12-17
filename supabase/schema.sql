-- 文字查重的扫描记录。只允许服务器（service role）读写，APP 通过 detector 函数访问。
create table if not exists public.plagiarism_scans (
  id          text primary key,
  status      text not null default 'pending',   -- pending / done / error
  score       numeric,                           -- 与网上内容重合的百分比 0~100
  total_words integer,
  matches     jsonb,                             -- [{title, url, matchedWords}]
  error       text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
alter table public.plagiarism_scans enable row level security;
