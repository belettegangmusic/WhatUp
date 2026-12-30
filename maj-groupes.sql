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
