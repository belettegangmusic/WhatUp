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
