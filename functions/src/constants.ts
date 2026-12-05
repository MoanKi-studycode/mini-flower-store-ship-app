export const FUNCTIONS_REGION = 'asia-southeast1';
export const MIN_INSTANCES = 0;
export const MAX_INSTANCES = 10;
export const FUNCTION_MEMORY = '256MiB' as const;
export const FUNCTION_TIMEOUT_SECONDS = 30;
export const FAMILY_SHIPPERS_TOPIC = 'family_shippers';

export const NEW_ORDER_CHANNEL_ID = 'new_orders';
export const URGENT_ALERT_CHANNEL_ID = 'urgent_order_alerts';

export const ORDERS_COLLECTION = 'orders';
export const FAMILY_MEMBERS_COLLECTION = 'family_members';

export const VIETNAM_TIMEZONE = 'Asia/Ho_Chi_Minh';

export const INVALID_FCM_TOKEN_ERROR_CODES = new Set<string>([
  'messaging/registration-token-not-registered',
  'messaging/invalid-registration-token',
]);
