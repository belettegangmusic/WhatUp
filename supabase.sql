
-- WHATUP! V2
-- Run this whole file in Supabase SQL Editor.
create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default 'WhatUp User',
  username text not null unique,
  avatar_url text
);
alter table public.profiles add column if not exists avatar_url text;

create table if not exists public.conversations (
  id uuid primary key default gen_random_uuid(),
  name text,
  kind text not null default 'direct' check (kind in ('direct','group')),
  created_at timestamptz not null default now()
);
create table if not exists public.conversation_members (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key (conversation_id,user_id)
);
create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid not null references public.profiles(id) on delete cascade,
  body text not null default '',
  kind text not null default 'text' check(kind in ('text','image','location','call')),
  attachment_url text,
  latitude double precision,
  longitude double precision,
  created_at timestamptz not null default now()
);
alter table public.conversations add column if not exists name text;
alter table public.conversations add column if not exists kind text not null default 'direct';
alter table public.messages add column if not exists kind text not null default 'text';
alter table public.messages add column if not exists attachment_url text;
alter table public.messages add column if not exists latitude double precision;
alter table public.messages add column if not exists longitude double precision;

create index if not exists messages_conversation_created_idx on public.messages(conversation_id,created_at);
create index if not exists conversation_members_user_idx on public.conversation_members(user_id);

create table if not exists public.device_tokens (
  user_id uuid not null references public.profiles(id) on delete cascade,
  token text not null,
  created_at timestamptz not null default now(),
  primary key(user_id,token)
);

alter table public.profiles enable row level security;
alter table public.conversations enable row level security;
alter table public.conversation_members enable row level security;
alter table public.messages enable row level security;
alter table public.device_tokens enable row level security;

-- Remove every older policy on these tables (they may be recursive).
do $$
declare p record;
begin
  for p in select policyname,tablename from pg_policies where schemaname='public'
    and tablename in ('profiles','conversations','conversation_members','messages','device_tokens') loop
    execute format('drop policy %I on public.%I',p.policyname,p.tablename);
  end loop;
end $$;

-- security definer: reads the member list without re-triggering RLS (no recursion).
create or replace function public.is_member(p_conversation_id uuid) returns boolean
language sql stable security definer set search_path=public as $$
 select exists(select 1 from public.conversation_members where conversation_id=p_conversation_id and user_id=auth.uid());
$$;

create policy "profiles readable by authenticated users" on public.profiles for select to authenticated using(true);
create policy "profiles update own" on public.profiles for update to authenticated using(id=auth.uid()) with check(id=auth.uid());
create policy "members can read conversations" on public.conversations for select to authenticated using(public.is_member(id));
create policy "members can read members" on public.conversation_members for select to authenticated using(public.is_member(conversation_id));
create policy "members can read messages" on public.messages for select to authenticated using(public.is_member(conversation_id));
create policy "members can send messages" on public.messages for insert to authenticated with check(sender_id=auth.uid() and public.is_member(conversation_id));
create policy "own device token" on public.device_tokens for all to authenticated using(user_id=auth.uid()) with check(user_id=auth.uid());
-- No insert policy on conversations/members: only the two functions below can create them.

-- Drop older versions so that return types can change.
drop function if exists public.search_profiles(text);
drop function if exists public.get_or_create_direct_conversation(uuid);
drop function if exists public.create_group_conversation(text,uuid[]);
drop function if exists public.get_my_conversations();
drop function if exists public.get_messages(uuid);
drop function if exists public.send_message(uuid,text,text,text,double precision,double precision);

create or replace function public.make_username(p_name text,p_email text) returns text
language plpgsql security definer set search_path=public as $$
declare base text; candidate text; n integer:=0;
begin
 base:=lower(regexp_replace(coalesce(p_name,split_part(p_email,'@',1)),'[^a-zA-Z0-9_]','','g'));
 if base='' then base:='user'; end if; candidate:=base;
 while exists(select 1 from public.profiles where username=candidate) loop n:=n+1; candidate:=base||n::text; end loop;
 return candidate;
end; $$;

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path=public as $$
declare display text;
begin
 display:=coalesce(new.raw_user_meta_data->>'display_name',split_part(coalesce(new.email,''),'@',1),'WhatUp User');
 insert into public.profiles(id,display_name,username) values(new.id,display,public.make_username(display,coalesce(new.email,'')))
 on conflict(id) do update set display_name=excluded.display_name;
 return new;
end; $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute procedure public.handle_new_user();

-- Profiles for accounts created before the trigger existed.
do $$
declare u record; display text;
begin
  for u in select * from auth.users a where not exists(select 1 from public.profiles p where p.id=a.id) loop
    display:=coalesce(u.raw_user_meta_data->>'display_name',split_part(coalesce(u.email,''),'@',1),'WhatUp User');
    insert into public.profiles(id,display_name,username) values(u.id,display,public.make_username(display,coalesce(u.email,'')));
  end loop;
end $$;

create or replace function public.search_profiles(p_query text)
returns table(id uuid,display_name text,username text,avatar_url text)
language sql security invoker as $$
 select p.id,p.display_name,p.username,p.avatar_url from public.profiles p
 where p.id<>auth.uid() and (p.display_name ilike '%'||p_query||'%' or p.username ilike '%'||replace(p_query,'@','')||'%')
 order by p.display_name limit 30;
$$;

create or replace function public.get_or_create_direct_conversation(p_other_user_id uuid)
returns table(id uuid) language plpgsql security definer set search_path=public as $$
declare cid uuid;
begin
 if auth.uid() is null then raise exception 'Not authenticated'; end if;
 if p_other_user_id=auth.uid() then raise exception 'You cannot message yourself'; end if;
 select c.id into cid from public.conversations c
 where c.kind='direct'
 and (select count(*) from public.conversation_members cm where cm.conversation_id=c.id)=2
 and exists(select 1 from public.conversation_members cm where cm.conversation_id=c.id and cm.user_id=auth.uid())
 and exists(select 1 from public.conversation_members cm where cm.conversation_id=c.id and cm.user_id=p_other_user_id) limit 1;
 if cid is null then
  insert into public.conversations(kind) values('direct') returning conversations.id into cid;
  insert into public.conversation_members(conversation_id,user_id) values(cid,auth.uid()),(cid,p_other_user_id);
 end if;
 return query select cid;
end; $$;

create or replace function public.create_group_conversation(p_name text,p_member_ids uuid[])
returns table(id uuid) language plpgsql security definer set search_path=public as $$
declare cid uuid; uid uuid;
begin
 if auth.uid() is null then raise exception 'Not authenticated'; end if;
 insert into public.conversations(name,kind) values(trim(p_name),'group') returning conversations.id into cid;
 insert into public.conversation_members(conversation_id,user_id) values(cid,auth.uid());
 foreach uid in array p_member_ids loop
   if uid<>auth.uid() then insert into public.conversation_members(conversation_id,user_id) values(cid,uid) on conflict do nothing; end if;
 end loop;
 return query select cid;
end; $$;

create or replace function public.get_my_conversations()
returns table(id uuid,title text,avatar text,member_count integer,last_message text,last_message_at timestamptz,unread boolean,is_group boolean,avatar_url text)
language sql security invoker as $$
with mine as(select conversation_id from public.conversation_members where user_id=auth.uid()),
people as(
 select cm.conversation_id,
        string_agg(p.display_name,', ' order by p.display_name) filter(where p.id<>auth.uid()) title,
        max(p.display_name) filter(where p.id<>auth.uid()) avatar,
        max(p.avatar_url) filter(where p.id<>auth.uid()) avatar_url
 from public.conversation_members cm join public.profiles p on p.id=cm.user_id
 where cm.conversation_id in(select conversation_id from mine) group by cm.conversation_id),
counts as(select conversation_id,count(*)::int member_count from public.conversation_members where conversation_id in(select conversation_id from mine) group by conversation_id),
latest as(select distinct on(m.conversation_id)m.conversation_id,m.body,m.created_at from public.messages m where m.conversation_id in(select conversation_id from mine) order by m.conversation_id,m.created_at desc)
select c.id,
 coalesce(c.name,people.title,'Conversation'),
 case when c.kind='group' then left(coalesce(c.name,'G'),1) else coalesce(left(people.avatar,1),'?') end,
 counts.member_count,latest.body,latest.created_at,false,(c.kind='group'),people.avatar_url
from public.conversations c join counts on counts.conversation_id=c.id
left join people on people.conversation_id=c.id left join latest on latest.conversation_id=c.id
where c.id in(select conversation_id from mine)
order by coalesce(latest.created_at,c.created_at) desc;
$$;

create or replace function public.get_messages(p_conversation_id uuid)
returns table(id uuid,conversation_id uuid,sender_id uuid,sender_name text,body text,created_at timestamptz,is_mine boolean,kind text,attachment_url text,latitude double precision,longitude double precision)
language sql security invoker as $$
select m.id,m.conversation_id,m.sender_id,p.display_name,m.body,m.created_at,(m.sender_id=auth.uid()),m.kind,m.attachment_url,m.latitude,m.longitude
from public.messages m join public.profiles p on p.id=m.sender_id
where m.conversation_id=p_conversation_id and exists(select 1 from public.conversation_members cm where cm.conversation_id=p_conversation_id and cm.user_id=auth.uid())
order by m.created_at asc;
$$;

create or replace function public.send_message(p_conversation_id uuid,p_body text,p_kind text default 'text',p_attachment_url text default null,p_latitude double precision default null,p_longitude double precision default null)
returns table(id uuid,conversation_id uuid,sender_id uuid,sender_name text,body text,created_at timestamptz,is_mine boolean,kind text,attachment_url text,latitude double precision,longitude double precision)
language plpgsql security invoker as $$
#variable_conflict use_column
declare result public.messages;
begin
 if not public.is_member(p_conversation_id) then raise exception 'Not a member'; end if;
 insert into public.messages(conversation_id,sender_id,body,kind,attachment_url,latitude,longitude)
 values(p_conversation_id,auth.uid(),trim(p_body),p_kind,p_attachment_url,p_latitude,p_longitude) returning * into result;
 return query select result.id,result.conversation_id,result.sender_id,p.display_name,result.body,result.created_at,true,result.kind,result.attachment_url,result.latitude,result.longitude
  from public.profiles p where p.id=result.sender_id;
end; $$;

create or replace function public.register_device_token(p_token text)
returns void language sql security invoker as $$
insert into public.device_tokens(user_id,token) values(auth.uid(),p_token) on conflict do nothing;
$$;

-- Realtime: add messages to the publication without failing if already present.
do $$
begin
  begin
    alter publication supabase_realtime add table public.messages;
  exception when duplicate_object then null;
  end;
end $$;

-- Storage bucket for profile and message photos.
insert into storage.buckets(id,name,public) values('whatup-media','whatup-media',true)
on conflict(id) do update set public=true;

drop policy if exists "whatup media read" on storage.objects;
create policy "whatup media read" on storage.objects for select using(bucket_id='whatup-media');
-- Each user writes only their own avatar, and photos only in their own conversations.
create or replace function public.can_write_media(p_name text) returns boolean
language sql stable security definer set search_path=public as $$
 select p_name='avatars/'||auth.uid()::text||'.jpg'
 or exists(select 1 from public.conversation_members cm where cm.user_id=auth.uid()
           and p_name like 'messages/'||cm.conversation_id::text||'/%');
$$;
drop policy if exists "whatup media upload" on storage.objects;
create policy "whatup media upload" on storage.objects for insert to authenticated with check(bucket_id='whatup-media' and public.can_write_media(name));
drop policy if exists "whatup media update" on storage.objects;
create policy "whatup media update" on storage.objects for update to authenticated using(bucket_id='whatup-media' and public.can_write_media(name));

-- Messages non lus (à exécuter une fois dans le SQL Editor de Supabase)
alter table public.conversation_members add column if not exists last_read_at timestamptz not null default now();

create or replace function public.get_my_conversations()
returns table(id uuid,title text,avatar text,member_count integer,last_message text,last_message_at timestamptz,unread boolean,is_group boolean,avatar_url text)
language sql security invoker as $$
with mine as(select conversation_id from public.conversation_members where user_id=auth.uid()),
people as(
 select cm.conversation_id,
        string_agg(p.display_name,', ' order by p.display_name) filter(where p.id<>auth.uid()) title,
        max(p.display_name) filter(where p.id<>auth.uid()) avatar,
        max(p.avatar_url) filter(where p.id<>auth.uid()) avatar_url
 from public.conversation_members cm join public.profiles p on p.id=cm.user_id
 where cm.conversation_id in(select conversation_id from mine) group by cm.conversation_id),
counts as(select conversation_id,count(*)::int member_count from public.conversation_members where conversation_id in(select conversation_id from mine) group by conversation_id),
latest as(select distinct on(m.conversation_id)m.conversation_id,m.body,m.created_at from public.messages m where m.conversation_id in(select conversation_id from mine) order by m.conversation_id,m.created_at desc)
select c.id,
 coalesce(c.name,people.title,'Conversation'),
 case when c.kind='group' then left(coalesce(c.name,'G'),1) else coalesce(left(people.avatar,1),'?') end,
 counts.member_count,latest.body,latest.created_at,
 exists(select 1 from public.messages um join public.conversation_members me
   on me.conversation_id=um.conversation_id and me.user_id=auth.uid()
   where um.conversation_id=c.id and um.sender_id<>auth.uid() and um.created_at>me.last_read_at),
 (c.kind='group'),people.avatar_url
from public.conversations c join counts on counts.conversation_id=c.id
left join people on people.conversation_id=c.id left join latest on latest.conversation_id=c.id
where c.id in(select conversation_id from mine)
order by coalesce(latest.created_at,c.created_at) desc;
$$;

create or replace function public.mark_read(p_conversation_id uuid)
returns void language sql security definer set search_path=public as $$
update public.conversation_members set last_read_at=now()
where conversation_id=p_conversation_id and user_id=auth.uid();
$$;

grant execute on function public.get_my_conversations() to authenticated;
grant execute on function public.mark_read(uuid) to authenticated;

-- Gestion des groupes, pseudos uniques, suppression des discussions.
-- À exécuter dans le SQL Editor de Supabase (peut être relancé sans risque).

alter table public.conversations add column if not exists created_by uuid references public.profiles(id) on delete set null;
alter table public.conversations add column if not exists avatar_url text;
alter table public.conversation_members add column if not exists last_read_at timestamptz not null default now();
alter table public.conversation_members add column if not exists cleared_at timestamptz;
alter table public.conversation_members add column if not exists hidden boolean not null default false;

-- 1. Pseudos uniques (sans tenir compte des majuscules)
-- Les doublons existants reçoivent un suffixe.
do $$
declare r record; candidate text; n integer;
begin
  for r in select id,username from (
      select id,username,row_number() over(partition by lower(username) order by id) rn from public.profiles
    ) d where d.rn>1 loop
    n:=1;
    loop
      candidate:=lower(r.username)||n::text;
      exit when not exists(select 1 from public.profiles where lower(username)=candidate);
      n:=n+1;
    end loop;
    update public.profiles set username=candidate where id=r.id;
  end loop;
end $$;
create unique index if not exists profiles_username_lower_key on public.profiles (lower(username));

create or replace function public.check_username() returns trigger language plpgsql as $$
begin
 if tg_op='UPDATE' and new.username is not distinct from old.username then return new; end if;
 new.username:=lower(regexp_replace(trim(new.username),'^@',''));
 if new.username !~ '^[a-z0-9_.]{1,30}$' then
   raise exception 'Pseudo invalide : 30 caractères maximum, lettres sans accent, chiffres, point ou _';
 end if;
 return new;
end; $$;
drop trigger if exists check_username on public.profiles;
create trigger check_username before insert or update on public.profiles for each row execute procedure public.check_username();

create or replace function public.make_username(p_name text,p_email text) returns text
language plpgsql security definer set search_path=public as $$
declare base text; candidate text; n integer:=0;
begin
 base:=left(lower(regexp_replace(coalesce(p_name,split_part(p_email,'@',1)),'[^a-zA-Z0-9_]','','g')),24);
 if base='' then base:='user'; end if; candidate:=base;
 while exists(select 1 from public.profiles where lower(username)=candidate) loop n:=n+1; candidate:=base||n::text; end loop;
 return candidate;
end; $$;

-- 2. Groupes. L'admin est le créateur ; si le créateur est inconnu (anciens groupes)
-- ou a quitté le groupe, tous les membres sont admins.
create or replace function public.is_group_admin(p_conversation_id uuid) returns boolean
language sql stable security definer set search_path=public as $$
 select public.is_member(p_conversation_id) and exists(
   select 1 from public.conversations c where c.id=p_conversation_id and c.kind='group'
   and (c.created_by is null or c.created_by=auth.uid()
        or not exists(select 1 from public.conversation_members m where m.conversation_id=c.id and m.user_id=c.created_by)));
$$;

create or replace function public.create_group_conversation(p_name text,p_member_ids uuid[])
returns table(id uuid) language plpgsql security definer set search_path=public as $$
declare cid uuid;
begin
 if auth.uid() is null then raise exception 'Not authenticated'; end if;
 insert into public.conversations(name,kind,created_by) values(trim(p_name),'group',auth.uid()) returning conversations.id into cid;
 insert into public.conversation_members(conversation_id,user_id) values(cid,auth.uid());
 insert into public.conversation_members(conversation_id,user_id)
   select cid,p.id from public.profiles p where p.id=any(p_member_ids) and p.id<>auth.uid();
 return query select cid;
end; $$;

create or replace function public.group_members(p_conversation_id uuid)
returns table(id uuid,display_name text,username text,avatar_url text,is_admin boolean)
language sql stable security definer set search_path=public as $$
 select p.id,p.display_name,p.username,p.avatar_url,(p.id=c.created_by) is true
 from public.conversation_members cm
 join public.profiles p on p.id=cm.user_id
 join public.conversations c on c.id=cm.conversation_id
 where cm.conversation_id=p_conversation_id and public.is_member(p_conversation_id)
 order by p.display_name;
$$;

create or replace function public.update_group(p_conversation_id uuid,p_name text default null,p_avatar_url text default null)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_member(p_conversation_id) then raise exception 'Vous ne faites pas partie de ce groupe'; end if;
 update public.conversations set
   name=coalesce(nullif(trim(p_name),''),name),
   avatar_url=coalesce(p_avatar_url,avatar_url)
 where id=p_conversation_id and kind='group';
end; $$;

create or replace function public.add_group_members(p_conversation_id uuid,p_member_ids uuid[])
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_member(p_conversation_id)
    or not exists(select 1 from public.conversations where id=p_conversation_id and kind='group')
 then raise exception 'Action impossible'; end if;
 insert into public.conversation_members(conversation_id,user_id)
   select p_conversation_id,p.id from public.profiles p where p.id=any(p_member_ids)
 on conflict do nothing;
end; $$;

-- Retirer un membre (admin) ou quitter le groupe (soi-même).
create or replace function public.remove_group_member(p_conversation_id uuid,p_user_id uuid)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_member(p_conversation_id)
    or not exists(select 1 from public.conversations where id=p_conversation_id and kind='group')
 then raise exception 'Action impossible'; end if;
 if p_user_id<>auth.uid() and not public.is_group_admin(p_conversation_id) then
   raise exception 'Seul l''admin peut retirer un membre';
 end if;
 delete from public.conversation_members where conversation_id=p_conversation_id and user_id=p_user_id;
 delete from public.conversations c where c.id=p_conversation_id
   and not exists(select 1 from public.conversation_members m where m.conversation_id=c.id);
end; $$;

create or replace function public.delete_group(p_conversation_id uuid)
returns void language plpgsql security definer set search_path=public as $$
begin
 if not public.is_group_admin(p_conversation_id) then raise exception 'Seul l''admin peut supprimer le groupe'; end if;
 delete from public.conversations where id=p_conversation_id;
end; $$;

-- 3. Supprimer une discussion privée : pour soi uniquement.
create or replace function public.delete_conversation(p_conversation_id uuid)
returns void language sql security definer set search_path=public as $$
 update public.conversation_members cm set cleared_at=now(),hidden=true,last_read_at=now()
 where cm.conversation_id=p_conversation_id and cm.user_id=auth.uid()
 and exists(select 1 from public.conversations c where c.id=cm.conversation_id and c.kind='direct');
$$;

create or replace function public.get_or_create_direct_conversation(p_other_user_id uuid)
returns table(id uuid) language plpgsql security definer set search_path=public as $$
declare cid uuid;
begin
 if auth.uid() is null then raise exception 'Not authenticated'; end if;
 if p_other_user_id=auth.uid() then raise exception 'You cannot message yourself'; end if;
 select c.id into cid from public.conversations c
 where c.kind='direct'
 and (select count(*) from public.conversation_members cm where cm.conversation_id=c.id)=2
 and exists(select 1 from public.conversation_members cm where cm.conversation_id=c.id and cm.user_id=auth.uid())
 and exists(select 1 from public.conversation_members cm where cm.conversation_id=c.id and cm.user_id=p_other_user_id) limit 1;
 if cid is null then
  insert into public.conversations(kind) values('direct') returning conversations.id into cid;
  insert into public.conversation_members(conversation_id,user_id) values(cid,auth.uid()),(cid,p_other_user_id);
 else
  update public.conversation_members cm set hidden=false where cm.conversation_id=cid and cm.user_id=auth.uid();
 end if;
 return query select cid;
end; $$;

drop function if exists public.get_my_conversations();
create function public.get_my_conversations()
returns table(id uuid,title text,avatar text,member_count integer,last_message text,last_message_at timestamptz,unread boolean,is_group boolean,avatar_url text,is_admin boolean)
language sql security invoker as $$
with mine as(select conversation_id,last_read_at,cleared_at,hidden from public.conversation_members where user_id=auth.uid()),
people as(
 select cm.conversation_id,
        count(*)::int member_count,
        string_agg(p.display_name,', ' order by p.display_name) filter(where p.id<>auth.uid()) title,
        max(p.display_name) filter(where p.id<>auth.uid()) avatar,
        max(p.avatar_url) filter(where p.id<>auth.uid()) avatar_url
 from public.conversation_members cm join public.profiles p on p.id=cm.user_id
 where cm.conversation_id in(select conversation_id from mine) group by cm.conversation_id)
select c.id,
 coalesce(c.name,people.title,'Conversation'),
 case when c.kind='group' then left(coalesce(c.name,'G'),1) else coalesce(left(people.avatar,1),'?') end,
 people.member_count,latest.body,latest.created_at,
 exists(select 1 from public.messages um where um.conversation_id=c.id and um.sender_id<>auth.uid()
        and um.created_at>mine.last_read_at),
 (c.kind='group'),
 case when c.kind='group' then c.avatar_url else people.avatar_url end,
 public.is_group_admin(c.id)
from mine
join public.conversations c on c.id=mine.conversation_id
join people on people.conversation_id=c.id
left join lateral(select m.body,m.created_at from public.messages m
  where m.conversation_id=c.id and (mine.cleared_at is null or m.created_at>mine.cleared_at)
  order by m.created_at desc limit 1) latest on true
where not mine.hidden or latest.created_at is not null
order by coalesce(latest.created_at,c.created_at) desc;
$$;

create or replace function public.get_messages(p_conversation_id uuid)
returns table(id uuid,conversation_id uuid,sender_id uuid,sender_name text,body text,created_at timestamptz,is_mine boolean,kind text,attachment_url text,latitude double precision,longitude double precision)
language sql security invoker as $$
select m.id,m.conversation_id,m.sender_id,p.display_name,m.body,m.created_at,(m.sender_id=auth.uid()),m.kind,m.attachment_url,m.latitude,m.longitude
from public.messages m
join public.profiles p on p.id=m.sender_id
join public.conversation_members cm on cm.conversation_id=m.conversation_id and cm.user_id=auth.uid()
where m.conversation_id=p_conversation_id and (cm.cleared_at is null or m.created_at>cm.cleared_at)
order by m.created_at asc;
$$;

-- Autorise aussi les photos de groupe.
create or replace function public.can_write_media(p_name text) returns boolean
language sql stable security definer set search_path=public as $$
 select p_name='avatars/'||auth.uid()::text||'.jpg'
 or exists(select 1 from public.conversation_members cm where cm.user_id=auth.uid()
           and (p_name like 'messages/'||cm.conversation_id::text||'/%'
             or p_name like 'groups/'||cm.conversation_id::text||'/%'));
$$;

grant execute on function public.get_my_conversations() to authenticated;
