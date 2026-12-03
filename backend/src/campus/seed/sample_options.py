"""Volume and distribution controls for the synthetic dataset."""

from typing import Annotated

from pydantic import BaseModel, Field, model_validator

ACCOUNT_TYPES = ("student", "employee", "alumni", "former_employee")
SCENARIOS = ("items", "skill", "help", "event", "purchase")
Weight = Annotated[int, Field(ge=0, le=1_000_000)]


class SampleOptions(BaseModel, frozen=True):
    seed: int = 108
    accounts: int = Field(default=5_000, ge=16)
    listings_per_account: int = Field(default=1, ge=0)
    messages_per_chat: int = Field(default=12, ge=2, le=1_000)
    archive_percent: int = Field(default=25, ge=1, le=99)
    event_capacity: int = Field(default=100, ge=1)
    account_weights: tuple[Weight, Weight, Weight, Weight] = (80, 10, 8, 2)
    scenario_weights: tuple[Weight, Weight, Weight, Weight, Weight] = (1, 1, 1, 1, 1)

    @model_validator(mode="after")
    def check_weights(self) -> SampleOptions:
        if not sum(self.account_weights) or not sum(self.scenario_weights):
            raise ValueError("each weight set must contain a positive weight")
        return self
