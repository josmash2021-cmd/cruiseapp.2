"""Cruise App — Pydantic request/response schemas."""

from datetime import datetime
from typing import Literal, Optional
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator


def _sanitize_check(value: str) -> str:
    """Light validation stub — full sanitization happens in security layer."""
    if not value:
        return value
    return value.strip()


# ═══════════════════════════════════════════════════════
#  Auth Schemas
# ═══════════════════════════════════════════════════════

class RegisterIn(BaseModel):
    first_name: str
    last_name: str
    email: Optional[str] = None
    phone: Optional[str] = None
    password: str
    photo_url: Optional[str] = None
    role: str = "rider"
    registration_source: Literal["app", "dispatch"] = "app"
    # YYYY-MM-DD. Required (and 25+, user spec 2026-09-27) for drivers;
    # optional for riders in this legacy payload (the phone onboarding
    # collects it at the name step) but age-gated 18+ whenever present.
    date_of_birth: Optional[str] = None
    # Driver gender (2026-10-23, owner spec): the guide's dress-code variant
    # (VIP/std × hombre/mujer) reads it. male/female; anything else ignored.
    gender: Optional[str] = None

    @field_validator('first_name', 'last_name')
    @classmethod
    def validate_name(cls, v):
        v = v.strip()
        if len(v) > 100:
            raise ValueError('Name too long')
        return v

    @field_validator('email')
    @classmethod
    def validate_email(cls, v):
        if v is None:
            return v
        v = v.strip().lower()
        if len(v) > 255 or '@' not in v:
            raise ValueError('Invalid email')
        return v

    @field_validator('password')
    @classmethod
    def validate_password(cls, v):
        if len(v) < 8 or len(v) > 128:
            raise ValueError('Password must be 8-128 characters')
        import re as _re
        if not _re.search(r'[A-Z]', v):
            raise ValueError('Password must contain at least one uppercase letter')
        if not _re.search(r'[a-z]', v):
            raise ValueError('Password must contain at least one lowercase letter')
        if not _re.search(r'[0-9]', v):
            raise ValueError('Password must contain at least one number')
        if not _re.search(r'[!@#$%^&*(),.?":{}|<>]', v):
            raise ValueError('Password must contain at least one special character')
        return v

    @model_validator(mode='after')
    def validate_driver_age(self):
        """Drivers must provide a date of birth and be at least 25 years old;
        a rider DOB is optional here but is 18+-gated when present."""
        if self.role == 'driver':
            if not self.date_of_birth:
                raise ValueError('Date of birth is required for driver registration')
            from utils.helpers import validate_driver_minimum_age
            validate_driver_minimum_age(self.date_of_birth)
        elif self.date_of_birth:
            from utils.helpers import validate_rider_minimum_age
            validate_rider_minimum_age(self.date_of_birth)
        return self

    @model_validator(mode='after')
    def normalize_dispatch_names(self):
        if self.registration_source == 'dispatch':
            from utils.helpers import _strip_accents
            self.first_name = _strip_accents(self.first_name)
            self.last_name = _strip_accents(self.last_name)
        return self


class CheckExistsIn(BaseModel):
    identifier: str
    role: Optional[str] = None


class LoginIn(BaseModel):
    identifier: str
    password: str
    role: Optional[str] = None


class CompleteLoginIn(BaseModel):
    login_token: str


class SetPasswordIn(BaseModel):
    """First password for an account created by phone/social (never had
    one). Identity is proven by the OTP already sent to that phone/email."""
    identifier: str  # email or phone, same normalization as login
    code: str
    new_password: str = Field(min_length=8, max_length=128)
    role: Optional[str] = None


class SocialAuthIn(BaseModel):
    provider: str
    id_token: str
    first_name: Optional[str] = None
    last_name: Optional[str] = None
    photo_url: Optional[str] = None
    role: str = "rider"
    login_only: bool = False


class PhoneLoginIn(BaseModel):
    phone: str
    code: str
    role: str = "driver"


class EmailLoginIn(BaseModel):
    email: str
    code: str
    role: str = "rider"


class SendOtpIn(BaseModel):
    phone: Optional[str] = None
    email: Optional[str] = None
    # Delivery channel for phone OTPs — "sms" (default) or "call" (voice call
    # via Twilio Verify). Ignored for email OTPs.
    channel: str = "sms"

    @model_validator(mode='after')
    def validate_contact(self):
        if not self.phone and not self.email:
            raise ValueError('Either phone or email is required')
        return self


class VerifyOtpIn(BaseModel):
    phone: Optional[str] = None
    email: Optional[str] = None
    code: str

    @model_validator(mode='after')
    def validate_contact(self):
        if not self.phone and not self.email:
            raise ValueError('Either phone or email is required')
        return self


class OwnerLogin(BaseModel):
    email: str
    password: str


class ApplyReferralIn(BaseModel):
    code: str


class VerifyRequestOcrIn(BaseModel):
    """OCR text of the scanned ID sent with POST /auth/verify-request."""
    id_ocr_text: Optional[str] = Field(default=None, max_length=4000)


class RiderPresenceIn(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)

    active: bool
    lat: Optional[float] = Field(default=None, ge=-90, le=90)
    lng: Optional[float] = Field(default=None, ge=-180, le=180)

    @model_validator(mode="after")
    def require_coordinates_when_active(self):
        if self.active and (self.lat is None or self.lng is None):
            raise ValueError("lat and lng are required when active")
        return self


class DemandIntentIn(BaseModel):
    """A rider typed a pickup or a dropoff (heat zones, 2026-11-05).
    lat/lng is always the PICKUP point — that is where the driver goes."""
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)

    lat: float = Field(ge=-90, le=90)
    lng: float = Field(ge=-180, le=180)
    step: Literal["pickup", "dropoff"]
    # What the panel's "Pidiendo ahora" shows (owner 2026-11-07). Optional:
    # builds before it send only the pickup point. Drivers never see these —
    # the heat map is still the 400 m cell around lat/lng.
    address: Optional[str] = Field(default=None, max_length=300)
    dropoff_lat: Optional[float] = Field(default=None, ge=-90, le=90)
    dropoff_lng: Optional[float] = Field(default=None, ge=-180, le=180)
    dropoff_address: Optional[str] = Field(default=None, max_length=300)
    # Para ahora o reserva (owner 2026-11-15, "ver si es reserva o book
    # instantáneo"). Optional: builds before it don't say. scheduled_at is
    # the reservation's pickup time when the rider already chose it.
    when: Optional[Literal["now", "scheduled"]] = None
    scheduled_at: Optional[datetime] = None

    @model_validator(mode="after")
    def dropoff_point_whole_and_only_with_dropoff(self):
        if (self.dropoff_lat is None) != (self.dropoff_lng is None):
            raise ValueError("dropoff_lat and dropoff_lng go together")
        if self.step != "dropoff" and (
                self.dropoff_lat is not None or self.dropoff_address):
            raise ValueError("dropoff fields need step 'dropoff'")
        if self.scheduled_at is not None and self.when != "scheduled":
            raise ValueError("scheduled_at needs when 'scheduled'")
        return self


class DemandTypingIn(BaseModel):
    """The rider is typing in the pickup or the dropoff search field and has
    not chosen an address yet (panel "Pidiendo ahora", owner 2026-11-07)."""
    model_config = ConfigDict(extra="forbid")

    field: Literal["pickup", "dropoff"] = "pickup"


# ═══════════════════════════════════════════════════════
#  Trip Schemas
# ═══════════════════════════════════════════════════════

class CreateTripIn(BaseModel):
    rider_id: int
    pickup_address: str
    dropoff_address: str
    pickup_lat: float
    pickup_lng: float
    dropoff_lat: float
    dropoff_lng: float
    fare: Optional[float] = None
    vehicle_type: Optional[str] = None
    scheduled_at: Optional[str] = None
    is_airport: bool = False
    airport_code: Optional[str] = None
    terminal: Optional[str] = None
    pickup_zone: Optional[str] = None
    notes: Optional[str] = None
    stripe_payment_intent_id: Optional[str] = None
    quote_id: Optional[str] = Field(default=None, exclude=True)
    # Booking-time intermediate stop (the "+" on the addresses page). One
    # per trip; lands in trips.stops with the same shape the mid-trip
    # endpoint writes, extra_cents 0 — the stop's miles are already priced
    # into the fare the rider confirmed.
    stop_lat: Optional[float] = None
    stop_lng: Optional[float] = None
    stop_address: Optional[str] = None


class RateTripIn(BaseModel):
    stars: int = Field(..., ge=1, le=5)
    comment: Optional[str] = Field(default=None, max_length=500)
    tip_amount: float = 0.0


class TripTipIn(BaseModel):
    tip_amount: float


class AcceptTripIn(BaseModel):
    driver_id: int


# ═══════════════════════════════════════════════════════
#  Driver Schemas
# ═══════════════════════════════════════════════════════

class DriverLocationIn(BaseModel):
    lat: float
    lng: float
    is_online: bool = True
    eta_seconds: int | None = Field(default=None, ge=0)
    heading: float | None = Field(default=None, ge=0, le=360)
    speed: float | None = Field(default=None, ge=0)
    captured_at: datetime | None = None
    # True only on the driver's own GO (or a Dispatch "online" request the
    # app acts on): the only kind of write that may lift a forced-offline
    # latch. Heartbeats leave it False (services/presence_latch.py).
    explicit: bool = False


class DriverDestinationIn(BaseModel):
    """Lyft-style destination filter ("heading to"). ttl_hours is accepted
    for forward compatibility; the effective expiry is the shared
    DESTINATION_TTL_HOURS (4 h) — see utils/helpers.py."""
    lat: float
    lng: float
    address: str | None = None
    ttl_hours: float = 4.0


class CashoutIn(BaseModel):
    amount: float
    # "instant" is the only method: 1.5% fee, debit card, $50 minimum.
    # The free "standard" ACH payout was retired — the endpoint rejects it
    # rather than silently upgrading it, since instant charges a fee the
    # driver never agreed to on an old build.
    method: str = "instant"


# ═══════════════════════════════════════════════════════
#  Payment Schemas
# ═══════════════════════════════════════════════════════

class PayoutMethodIn(BaseModel):
    method_type: str
    display_name: str
    set_default: bool = False


class RiderPaymentMethodIn(BaseModel):
    method_type: str
    display_name: str
    stripe_pm_id: Optional[str] = None
    # NOTE: Raw bank account numbers are NOT accepted. Use stripe_pm_id
    # for cards or plaid_token for Plaid-linked bank accounts.
    account_type: Optional[str] = None  # 'checking' or 'savings'
    bank_name: Optional[str] = None
    plaid_token: Optional[str] = None  # Plaid verification token (optional)
    set_default: bool = False


class SaveWalletMethodIn(BaseModel):
    """Persist the card behind a confirmed Apple Pay / Google Pay intent.
    One of the two ids is required: a PaymentIntent (a ride hold) or a
    SetupIntent (a scheduled ride saving its card, no charge)."""
    payment_intent_id: Optional[str] = None
    setup_intent_id: Optional[str] = None
    method_type: str  # 'apple_pay' | 'google_pay'


class BankAccountAttachIn(BaseModel):
    # Financial Connections account id (fca_...) collected client-side by the
    # native Stripe SDK. Raw account/routing numbers are never accepted.
    account_id: str


class WalletTopUpIn(BaseModel):
    amount: float
    payment_method_id: Optional[str] = None


class WalletWithdrawIn(BaseModel):
    amount: float
    payout_method_id: int


class PaymentIntentIn(BaseModel):
    amount: int
    currency: str = "usd"
    payment_method_id: Optional[str] = None
    trip_id: Optional[int] = None
    hold_only: bool = False


class PayPalOrderIn(BaseModel):
    amount: str = "1.00"
    currency: str = "USD"
    description: str = "Cruise ride payment"


class PayPalCaptureIn(BaseModel):
    order_id: str


# ═══════════════════════════════════════════════════════
#  Dispatch Schemas
# ═══════════════════════════════════════════════════════

class DispatchRequestIn(BaseModel):
    rider_id: int
    pickup_address: str
    dropoff_address: str
    pickup_lat: float
    pickup_lng: float
    dropoff_lat: float
    dropoff_lng: float
    fare: Optional[float] = None
    vehicle_type: Optional[str] = None
    is_airport: bool = False
    airport_code: Optional[str] = None
    terminal: Optional[str] = None
    pickup_zone: Optional[str] = None
    notes: Optional[str] = None
    scheduled_at: Optional[str] = None
    meet_inside: bool = False
    stripe_payment_intent_id: Optional[str] = None
    quote_id: Optional[str] = Field(default=None, exclude=True)
    # Booking-time stop — same handling as CreateTripIn.
    stop_lat: Optional[float] = None
    stop_lng: Optional[float] = None
    stop_address: Optional[str] = None


# ═══════════════════════════════════════════════════════
#  Admin Schemas
# ═══════════════════════════════════════════════════════

class AdminStatsResponse(BaseModel):
    total_trips_today: int
    active_trips: int
    pending_trips: int
    active_drivers: int
    total_revenue_today: float
    avg_trip_time: float
    completion_rate: float


class AdminUpdateTripIn(BaseModel):
    status: Optional[str] = None
    driver_id: Optional[int] = None
    fare: Optional[float] = None
    vehicle_type: Optional[str] = None
    notes: Optional[str] = None
    cancel_reason: Optional[str] = None


class AdminCancelTripIn(BaseModel):
    reason: Optional[str] = None


class AdminTripQuoteIn(BaseModel):
    """Dispatch-panel ride quote (2026-10-26): prices one rider's route
    server-side so the panel never quotes by hand. vehicle_type selects the
    tier whose driver estimate/platform credit ride at the top level; the
    full per-tier snapshots ride in `quotes`."""
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)
    rider_id: int = Field(..., gt=0)
    pickup_address: str = Field(..., min_length=1, max_length=500)
    pickup_lat: float = Field(..., ge=-90, le=90)
    pickup_lng: float = Field(..., ge=-180, le=180)
    dropoff_address: str = Field(..., min_length=1, max_length=500)
    dropoff_lat: float = Field(..., ge=-90, le=90)
    dropoff_lng: float = Field(..., ge=-180, le=180)
    stop_address: Optional[str] = Field(default=None, max_length=500)
    stop_lat: Optional[float] = Field(default=None, ge=-90, le=90)
    stop_lng: Optional[float] = Field(default=None, ge=-180, le=180)
    scheduled_at: Optional[str] = Field(default=None, max_length=40)
    vehicle_type: str = Field(default="standard", max_length=30)


class AdminCreateTripIn(BaseModel):
    """Dispatch-panel trip creation (2026-10-26). Pricing always comes from
    a server quote (`quote_id`); there is deliberately no `fare` field.
    funding_mode "platform" = courtesy: the rider pays nothing and the
    platform credits the driver 90% of the original fare at completion."""
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)
    rider_id: int = Field(..., gt=0)
    pickup_address: str = Field(..., min_length=1, max_length=500)
    pickup_lat: float = Field(..., ge=-90, le=90)
    pickup_lng: float = Field(..., ge=-180, le=180)
    dropoff_address: str = Field(..., min_length=1, max_length=500)
    dropoff_lat: float = Field(..., ge=-90, le=90)
    dropoff_lng: float = Field(..., ge=-180, le=180)
    stop_address: Optional[str] = Field(default=None, max_length=500)
    stop_lat: Optional[float] = Field(default=None, ge=-90, le=90)
    stop_lng: Optional[float] = Field(default=None, ge=-180, le=180)
    vehicle_type: Optional[str] = Field(default=None, max_length=30)
    scheduled_at: Optional[str] = Field(default=None, max_length=40)
    notes: Optional[str] = Field(default=None, max_length=1000)
    quote_id: Optional[str] = Field(default=None, exclude=True)
    funding_mode: Literal["rider", "platform"] = "rider"
    allow_courtesy_when_unpaid: bool = False
    tip_amount: float = Field(default=0.0, ge=0, le=100)
    tip_funding: Optional[Literal["rider", "platform"]] = None
    target_driver_id: Optional[int] = Field(default=None, gt=0)
    # The rider's card dispatch picked (rider_payment_methods.id, 2026-11-15).
    # It becomes the rider's default: every later charge uses the default.
    payment_method_id: Optional[int] = Field(default=None, gt=0)
    # The airline when one end is at an airport (2026-11-16): the trip then
    # reads "FLL · Terminal 1 — United Airlines" like an app airport booking.
    airport_end: Optional[Literal["pickup", "dropoff"]] = None
    airline: Optional[str] = Field(default=None, max_length=80)
    # Dispatch sets the price and the driver's share (owner 2026-12-12).
    # custom_fare replaces the quote's price — no promotion applies to it;
    # what the rider pays (or, "Paga Cruise", what the trip is worth).
    # driver_share_percent replaces the policy % on this trip only, 50-100
    # (a VIP 60-70, checked in dispatch_trip_booking; owner 2026-12-14).
    custom_fare: Optional[float] = Field(default=None, ge=3, le=2000)
    driver_share_percent: Optional[int] = Field(default=None, ge=50, le=100)


class AdminNotificationIn(BaseModel):
    user_id: int = Field(..., gt=0)
    title: str = Field(..., min_length=1, max_length=255)
    body: str = Field(..., min_length=1, max_length=4000)
    data: Optional[dict] = None

    @field_validator("title", "body")
    @classmethod
    def validate_text(cls, value):
        value = value.strip()
        if not value:
            raise ValueError("Notification text cannot be blank")
        return value


PLATE_STATE_CODES = frozenset({
    "AL", "AK", "AZ", "AR", "CA", "CO", "CT", "DE", "DC", "FL", "GA",
    "HI", "ID", "IL", "IN", "IA", "KS", "KY", "LA", "ME", "MD", "MA",
    "MI", "MN", "MS", "MO", "MT", "NE", "NV", "NH", "NJ", "NM", "NY",
    "NC", "ND", "OH", "OK", "OR", "PA", "RI", "SC", "SD", "TN", "TX",
    "UT", "VT", "VA", "WA", "WV", "WI", "WY", "PR",
})


class AdminVehicleUpdateIn(BaseModel):
    make: Optional[str] = Field(None, max_length=100)
    model: Optional[str] = Field(None, max_length=100)
    year: Optional[int] = Field(None, ge=1900, le=2100)
    color: Optional[str] = Field(None, max_length=50)
    plate: Optional[str] = Field(None, max_length=15)
    plate_state: Optional[str] = None
    vehicle_type: Optional[str] = None

    @field_validator("make", "model")
    @classmethod
    def validate_required_text(cls, value):
        if value is not None:
            value = value.strip()
            if not value:
                raise ValueError("Make and model cannot be blank")
        return value

    @field_validator("color")
    @classmethod
    def validate_color(cls, value):
        return value.strip() if value is not None else value

    @field_validator("plate")
    @classmethod
    def validate_plate(cls, value):
        if value is None:
            return value
        value = value.strip().upper()
        import re as _re
        if not _re.fullmatch(r"[A-Z0-9][A-Z0-9 \-]{0,14}", value):
            raise ValueError("Invalid license plate")
        return value

    @field_validator("plate_state")
    @classmethod
    def validate_plate_state(cls, value):
        if value is None or not value.strip():
            return None
        value = value.strip().upper()
        if value not in PLATE_STATE_CODES:
            raise ValueError("Invalid plate state")
        return value

    @field_validator("vehicle_type")
    @classmethod
    def validate_vehicle_type(cls, value):
        if value is None:
            return value
        from services.vehicle_tiers import LEGACY_TIER_MAP, TIERS
        normalized = value.strip().lower().replace("-", "_").replace(" ", "_")
        value = LEGACY_TIER_MAP.get(normalized, normalized)
        if value not in TIERS:
            raise ValueError("Invalid vehicle category")
        return value


class VehicleIn(BaseModel):
    make: Optional[str] = None
    model: Optional[str] = None
    year: Optional[int] = None
    color: Optional[str] = None
    plate: Optional[str] = None
    vin: Optional[str] = None
    doors: Optional[int] = None
    seatbelts: Optional[int] = None
class ZeroToleranceReportIn(BaseModel):
    """Rider intake for a zero-tolerance (drug/alcohol) complaint."""
    driver_id: Optional[int] = None  # derived from trip_id when omitted
    trip_id: Optional[int] = None
    category: str = "impairment"
    description: Optional[str] = None


class ZeroToleranceResolveIn(BaseModel):
    action: str  # "restore" | "deactivate"
    notes: Optional[str] = None
    resolved_by: Optional[str] = None
