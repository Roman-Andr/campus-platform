from campus.core.i18n import N_
from campus.core.web import ProblemType

AI_CONSENT_REQUIRED = ProblemType(
    "ai-consent-required", 403, N_("AI provider consent required")
)
AI_QUOTA_EXCEEDED = ProblemType("ai-quota-exceeded", 429, N_("AI quota exceeded"))
AI_UNAVAILABLE = ProblemType("ai-unavailable", 503, N_("AI temporarily unavailable"))
