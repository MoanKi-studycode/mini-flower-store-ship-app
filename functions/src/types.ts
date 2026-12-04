export type OrderStatus = 'PENDING' | 'DELIVERING' | 'DELIVERED' | 'CANCELLED';

export type FlowerType = 'BOUQUET' | 'BASKET' | 'STAND' | 'WREATH';

export type DeliveryTimeMode =
  | 'NOW'
  | 'IN_15M'
  | 'IN_30M'
  | 'EARLY_MORNING'
  | 'CUSTOM';

export type PaymentStatus = 'PAID_TRANSFER' | 'UNPAID';

export interface TimestampLike {
  toDate(): Date;
}

export interface FamilyMemberDocument {
  uid?: string;
  displayName?: string;
  phone?: string;
  fcmToken?: string | null;
  isActive?: boolean;
}

export interface OrderDocument {
  id?: string;
  createdBy?: string;
  createdByName?: string;
  updatedBy?: string | null;
  assignedTo?: string | null;
  assignedToName?: string | null;
  status?: OrderStatus;
  flowerType?: FlowerType;
  bannerText?: string | null;
  flowerPhotoUrl?: string | null;
  podPhotoUrl?: string | null;
  recipientName?: string | null;
  recipientPhone?: string | null;
  addressText?: string;
  deliveryTimeMode?: DeliveryTimeMode;
  scheduledAt?: TimestampLike | Date | null;
  paymentStatus?: PaymentStatus;
  codAmount?: number;
  note?: string | null;
  cancelReason?: string | null;
  lastAlertMessage?: string | null;
}

export interface FcmNotificationContent {
  title: string;
  body: string;
  channelId: string;
  data: Record<string, string>;
}
