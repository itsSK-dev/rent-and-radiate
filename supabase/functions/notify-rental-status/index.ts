import { createClient } from 'npm:@supabase/supabase-js@2'
import { corsHeaders } from 'npm:@supabase/supabase-js@2/cors'

interface Recipient { email: string; name?: string }

// Allow-list of event keys. Keeps headlines/messages from being injected arbitrarily.
const ALLOWED_EVENT_PREFIXES = [
  'order-', 'rental-', 'delivery-', 'return-', 'extension-', 'refund-', 'dispute-', 'payment-',
]

function isAllowedEventKey(key: string) {
  return ALLOWED_EVENT_PREFIXES.some((p) => key.startsWith(p))
}

// Wording used when a shop owner triggers an email. Shop owners never write the
// headline or status line of a platform email themselves — it is chosen here
// from the event, so a shop cannot send customers arbitrary text in our name.
const SAFE_TEXT: Record<string, Record<string, [string, string]>> = {
  order: {
    confirmed: ['Order confirmed', 'Your order has been confirmed.'],
    accepted: ['Order accepted', 'Your order has been accepted by the store.'],
    rejected: ['Order rejected', 'Unfortunately the store could not accept your order.'],
    packing: ['Order is being packed', 'Your order is now being packed.'],
    packed: ['Order packed', 'Your order is packed and ready for delivery.'],
    ready_for_pickup: ['Order ready', 'Your order is ready for pickup.'],
    out_for_delivery: ['Out for delivery', 'Your order is on its way.'],
    delivered: ['Order delivered', 'Your order has been delivered. Enjoy!'],
    cancelled: ['Order cancelled', 'This order has been cancelled.'],
  },
  delivery: {
    accepted: ['Your order has been accepted', 'Status: accepted'],
    packed: ['Your order is packed', 'Status: packed'],
    out_for_delivery: ['Your order is out for delivery', 'Status: out for delivery'],
    delivered: ['Your order has been delivered', 'Status: delivered'],
  },
  return: {
    approved: ['Return approved', 'Return status: approved'],
    rejected: ['Return request rejected', 'Return status: rejected'],
    pickup_scheduled: ['Return pickup scheduled', 'Return status: pickup scheduled'],
    picked_up: ['Return picked up', 'Return status: picked up'],
    returned_to_store: ['Return received by store', 'Return status: returned to store'],
    refund_processed: ['Refund processed', 'Return status: refund processed'],
    completed: ['Return completed', 'Return status: completed'],
  },
  extension: {
    approved: ['Extension approved', 'Your rental extension was approved.'],
    rejected: ['Extension request declined', 'Your store could not approve this extension.'],
  },
}

function safeTextFor(eventKey: string): { headline: string; statusLine: string } {
  const [group, ...rest] = eventKey.split('-')
  const status = rest.join('_').toLowerCase().replace(/[^a-z_]/g, '').replace(/_+$/g, '')
  const hit = SAFE_TEXT[group]?.[status]
  if (hit) return { headline: hit[0], statusLine: hit[1] }
  const label = group === 'return' ? 'Return' : group === 'refund' ? 'Refund' : 'Order'
  return { headline: `${label} update`, statusLine: `There is an update on your ${label.toLowerCase()}.` }
}

// A shop's optional note is passed on as plain text, clearly attributed to the
// shop, with links removed.
function shopNote(message: unknown, storeName: string | undefined): string | undefined {
  if (typeof message !== 'string') return undefined
  const cleaned = message
    .replace(/(https?:\/\/|www\.)\S+/gi, '[link removed]')
    .replace(/[<>]/g, '')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, 500)
  if (!cleaned) return undefined
  return `Note from ${storeName || 'the shop'}: ${cleaned}`
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { headers: corsHeaders })

  const supabaseUrl = Deno.env.get('SUPABASE_URL')!
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY')!
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!

  // --- Auth: identify the caller ---
  const authHeader = req.headers.get('Authorization') ?? ''
  const token = authHeader.startsWith('Bearer ') ? authHeader.slice(7) : ''
  if (!token) return json({ error: 'Unauthorized' }, 401)

  const userClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
  })
  const admin = createClient(supabaseUrl, serviceKey)

  const { data: userData, error: userErr } = await userClient.auth.getUser()
  if (userErr || !userData?.user) return json({ error: 'Unauthorized' }, 401)

  const callerId = userData.user.id
  const callerRole = (userData.user as any).role as string | undefined
  const isServiceRole = callerRole === 'service_role'

  let body: any
  try { body = await req.json() } catch {
    return json({ error: 'Invalid JSON' }, 400)
  }

  const {
    rentalId,
    eventKey,
    headline,
    statusLine,
    message,
    audience = ['customer', 'store'],
  } = body ?? {}

  if (!rentalId || !eventKey || !headline) {
    return json({ error: 'rentalId, eventKey and headline are required' }, 400)
  }
  if (typeof eventKey !== 'string' || !isAllowedEventKey(eventKey)) {
    return json({ error: 'invalid eventKey' }, 400)
  }
  if (typeof headline !== 'string' || headline.length > 140) {
    return json({ error: 'invalid headline' }, 400)
  }
  if (statusLine && (typeof statusLine !== 'string' || statusLine.length > 200)) {
    return json({ error: 'invalid statusLine' }, 400)
  }
  if (message && (typeof message !== 'string' || message.length > 1000)) {
    return json({ error: 'invalid message' }, 400)
  }

  const { data: rental, error: rErr } = await admin
    .from('rentals')
    .select('id, customer_id, store_id, product:products(title), store:stores(name, owner_id)')
    .eq('id', rentalId)
    .maybeSingle()

  if (rErr || !rental) return json({ error: 'Rental not found' }, 404)

  // --- Authorization: only admins, store owner of the rental, or service-role calls ---
  let trustedCaller = isServiceRole
  if (!isServiceRole) {
    if (!callerId) return json({ error: 'Forbidden' }, 403)
    const { data: isAdminData } = await admin.rpc('has_role', {
      _user_id: callerId, _role: 'admin',
    })
    const isAdmin = isAdminData === true
    const isStoreOwner = (rental as any).store?.owner_id === callerId
    if (!isAdmin && !isStoreOwner) {
      return json({ error: 'Forbidden' }, 403)
    }
    trustedCaller = isAdmin
  }

  // Only the platform (backend or an administrator) may write its own wording.
  const storeNameForNote = (rental as any).store?.name as string | undefined
  const safe = safeTextFor(eventKey)
  const finalHeadline: string = trustedCaller ? headline : safe.headline
  const finalStatusLine: string | undefined = trustedCaller ? statusLine : safe.statusLine
  const finalMessage: string | undefined = trustedCaller ? message : shopNote(message, storeNameForNote)

  const recipients: { kind: string; rec: Recipient }[] = []

  async function emailFor(userId: string): Promise<Recipient | null> {
    if (!userId) return null
    const { data, error } = await (admin as any).auth.admin.getUserById(userId)
    if (error || !data?.user?.email) return null
    const { data: prof } = await admin.from('profiles').select('full_name').eq('id', userId).maybeSingle()
    return { email: data.user.email, name: (prof as any)?.full_name || undefined }
  }

  if (audience.includes('customer')) {
    const r = await emailFor(rental.customer_id)
    if (r) recipients.push({ kind: 'customer', rec: r })
  }
  if (audience.includes('store') && (rental as any).store?.owner_id) {
    const r = await emailFor((rental as any).store.owner_id)
    if (r) recipients.push({ kind: 'store', rec: r })
  }

  const sent: any[] = []

  for (const { kind, rec } of recipients) {
    const templateData = {
      recipientName: rec.name,
      headline: finalHeadline,
      statusLine: finalStatusLine,
      message: kind === 'store'
        ? (finalMessage ? `Customer update: ${finalMessage}` : `Action update for order ${rental.id.slice(0,8)}.`)
        : finalMessage,
      productTitle: (rental as any).product?.title,
      storeName: (rental as any).store?.name,
      orderId: rental.id.slice(0, 8),
    }
    const idempotencyKey = `rental-${rental.id}-${eventKey}-${kind}`
    // Invoke send-transactional-email using the service-role client so it
    // passes the service-role JWT (required by that function's role check).
    const { data, error } = await admin.functions.invoke('send-transactional-email', {
      body: {
        templateName: 'status-update',
        recipientEmail: rec.email,
        idempotencyKey,
        templateData,
      },
    })
    sent.push({ kind, ok: !error, error: error?.message })
  }

  return json({ ok: true, sent })

  function json(payload: unknown, status = 200) {
    return new Response(JSON.stringify(payload), {
      status,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    })
  }
})
