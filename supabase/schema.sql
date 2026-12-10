-- شغّل هذا الملف كاملًا في Supabase: SQL Editor > New query > Run
create table public.wallets (
  user_id uuid primary key references auth.users on delete cascade,
  balance bigint not null default 0 check (balance >= 0)
);
create table public.transactions (
  id bigint generated always as identity primary key,
  from_user uuid, to_user uuid,
  amount bigint not null check (amount > 0),
  kind text not null, note text,
  created_at timestamptz not null default now()
);
create table public.tags (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null references auth.users on delete cascade,
  name text not null, amount bigint not null check (amount > 0),
  created_at timestamptz not null default now()
);
alter table public.wallets enable row level security;
alter table public.transactions enable row level security;
alter table public.tags enable row level security;
create policy "own wallet" on public.wallets for select using (user_id = auth.uid());
create policy "own tx" on public.transactions for select
  using (from_user = auth.uid() or to_user = auth.uid());
-- لا توجد سياسات كتابة: كل التعديلات تمر عبر الدوال أدناه فقط.

create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin insert into wallets(user_id) values (new.id); return new; end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

create function public._move(src uuid, dst uuid, amt bigint, k text, nt text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if amt <= 0 then raise exception 'invalid amount'; end if;
  if src = dst then raise exception 'same account'; end if;
  perform 1 from wallets where user_id in (src, dst) order by user_id for update;
  if (select balance from wallets where user_id = src) < amt then
    raise exception 'insufficient funds'; end if;
  update wallets set balance = balance - amt where user_id = src;
  update wallets set balance = balance + amt where user_id = dst;
  insert into transactions(from_user, to_user, amount, kind, note) values (src, dst, amt, k, nt);
end $$;

create function public.transfer(p_email text, p_amount bigint) returns void
language plpgsql security definer set search_path = public as $$
declare dst uuid;
begin
  if auth.uid() is null then raise exception 'not authenticated'; end if;
  select id into dst from auth.users where lower(email) = lower(trim(p_email));
  if dst is null then raise exception 'recipient not found'; end if;
  perform _move(auth.uid(), dst, p_amount, 'transfer', lower(trim(p_email)));
end $$;

create function public.create_tag(p_name text, p_amount bigint) returns uuid
language plpgsql security definer set search_path = public as $$
declare tid uuid;
begin
  if auth.uid() is null then raise exception 'not authenticated'; end if;
  if p_amount <= 0 or length(trim(p_name)) = 0 then raise exception 'invalid tag'; end if;
  insert into tags(owner, name, amount) values (auth.uid(), left(trim(p_name), 40), p_amount)
    returning id into tid;
  return tid;
end $$;

create function public.tag_info(p_tag uuid) returns table(name text, amount bigint)
language sql security definer set search_path = public as $$
  select name, amount from tags where id = p_tag and auth.uid() is not null $$;

create function public.pay_tag(p_tag uuid) returns void
language plpgsql security definer set search_path = public as $$
declare t tags%rowtype;
begin
  if auth.uid() is null then raise exception 'not authenticated'; end if;
  select * into t from tags where id = p_tag;
  if not found then raise exception 'tag not found'; end if;
  perform _move(auth.uid(), t.owner, t.amount, 'payment', t.name);
end $$;

revoke all on function public._move(uuid,uuid,bigint,text,text) from public, anon, authenticated;
revoke all on function public.transfer(text,bigint), public.create_tag(text,bigint),
  public.tag_info(uuid), public.pay_tag(uuid) from public, anon;
grant execute on function public.transfer(text,bigint), public.create_tag(text,bigint),
  public.tag_info(uuid), public.pay_tag(uuid) to authenticated;

-- شحن رصيد يدوي (للاختبار فقط، من SQL Editor):
-- update wallets set balance = balance + 5000 where user_id = (select id from auth.users where email = 'you@example.com');
