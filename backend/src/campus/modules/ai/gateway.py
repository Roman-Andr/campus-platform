"""The only caller of AI providers, for both text and embedding requests."""

import asyncio
from collections.abc import Sequence
from dataclasses import dataclass
from typing import Any, Literal, overload
from uuid import UUID

from openai import AsyncOpenAI, OpenAIError
from pydantic_ai import Agent, Embedder
from pydantic_ai.embeddings import EmbeddingResult, infer_embedding_model
from pydantic_ai.exceptions import (
    AgentRunError,
    ModelHTTPError,
    UserError,
)
from pydantic_ai.models import infer_model, parse_model_id
from pydantic_ai.models.openai import OpenAIResponsesModelSettings
from pydantic_ai.providers import Provider
from pydantic_ai.providers.openai import OpenAIProvider
from pydantic_ai.usage import RunUsage, UsageLimits
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker

from campus.core.config import Settings
from campus.core.web import ProblemError
from campus.modules.ai.policy import effective_policy, policy_row
from campus.modules.ai.privacy import pseudonymize
from campus.modules.ai.problems import AI_CONSENT_REQUIRED, AI_UNAVAILABLE
from campus.modules.ai.usage import reserve, settle
from campus.modules.identity import ai_provider_allowed, lock_consent_state


@dataclass(frozen=True, slots=True)
class Embedding:
    model: str
    vector: Sequence[float]


@dataclass(frozen=True, slots=True)
class _Text:
    prompt: str
    instructions: str = ""


@dataclass(frozen=True, slots=True)
class _Embed:
    text: str
    input_type: Literal["query", "document"]
    model: str | None
    timeout: float | None
    deadline: float | None


def _provider_timeout(call: _Text | _Embed, settings: Settings) -> float:
    if not isinstance(call, _Embed):
        return settings.ai_timeout
    timeout = call.timeout or settings.ai_embedding_timeout
    if call.deadline is not None:
        timeout = min(timeout, call.deadline - asyncio.get_running_loop().time())
        if timeout <= 0:
            raise ProblemError(AI_UNAVAILABLE)
    return timeout


def configured_model(identifier: str) -> tuple[str | None, str | None]:
    """Read model metadata without constructing a provider or accessing its keys."""
    identifier = identifier.strip()
    if not identifier:
        return None, None
    return parse_model_id(identifier)


class AiGateway:
    """Use a session factory so usage commits independently of feature writes."""

    def __init__(
        self, sessions: async_sessionmaker[AsyncSession], settings: Settings
    ) -> None:
        self._sessions = sessions
        self._settings = settings

    async def generate_text(
        self, user_id: UUID, prompt: str, *, instructions: str = ""
    ) -> str:
        """Generate text with untrusted content in the user message only."""
        return await self._call(user_id, _Text(prompt, instructions))

    async def embed(  # noqa: PLR0913 - caller-specific embedding budget and model
        self,
        user_id: UUID,
        text: str,
        *,
        input_type: Literal["query", "document"],
        model: str | None = None,
        provider_timeout: float | None = None,
        deadline: float | None = None,
    ) -> Embedding:
        """Generate a vector and retain the configured model identifier."""
        return await self._call(
            user_id, _Embed(text, input_type, model, provider_timeout, deadline)
        )

    async def _check_consent(self, session: AsyncSession, user_id: UUID) -> None:
        await lock_consent_state(session, user_id, shared=True)
        if not await ai_provider_allowed(session, user_id):
            raise ProblemError(AI_CONSENT_REQUIRED)

    @overload
    async def _call(self, user_id: UUID, call: _Text) -> str: ...

    @overload
    async def _call(self, user_id: UUID, call: _Embed) -> Embedding: ...

    async def _call(self, user_id: UUID, call: _Text | _Embed) -> str | Embedding:
        settings = self._settings
        embedding = isinstance(call, _Embed)
        default_model = (
            settings.ai_embedding_model if embedding else settings.ai_model
        ).strip()
        model_name = (
            call.model if isinstance(call, _Embed) and call.model else default_model
        )
        if not settings.ai_model.strip() or not default_model:
            raise ProblemError(AI_UNAVAILABLE)

        async with self._sessions.begin() as session:
            policy = effective_policy(await policy_row(session, lock="read"), settings)
            if not policy.enabled:
                raise ProblemError(AI_UNAVAILABLE)
            await self._check_consent(session, user_id)
            inputs = (
                (call.text,)
                if isinstance(call, _Embed)
                else (call.prompt, call.instructions)
            )
            masked, aliases = await pseudonymize(session, inputs)
            # UTF-8 bytes plus envelope overhead conservatively estimate input.
            estimated = sum(len(value.encode()) for value in masked)
            if not embedding:
                estimated += settings.ai_prompt_overhead_tokens
            reservation = await reserve(
                session,
                user_id,
                settings,
                policy,
                max(1, estimated),
                embedding=embedding,
            )

        charged: int | None = None
        usage = RunUsage()
        try:
            async with self._sessions.begin() as session:
                if not (await policy_row(session, lock="read")).enabled:
                    raise ProblemError(AI_UNAVAILABLE)
                # Recheck after committing the reservation. Keep publication
                # and revocation blocked while data is in flight.
                await self._check_consent(session, user_id)
                timeout = _provider_timeout(call, settings)
                charged = reservation.tokens  # An interrupted request may be billable.
                async with asyncio.timeout(timeout):
                    if isinstance(call, _Embed):
                        result = await _embed(model_name, masked[0], call.input_type)
                        charged = result.usage.total_tokens or reservation.tokens
                        if len(result.embeddings) != 1 or not result.embeddings[0]:
                            raise ProblemError(AI_UNAVAILABLE)
                        return Embedding(model_name, result.embeddings[0])
                    result_text = await _generate(
                        model_name, masked, usage, reservation.output_tokens
                    )
                    charged = usage.total_tokens or reservation.tokens
                    return aliases.restore(result_text)
        except ModelHTTPError:
            charged = usage.total_tokens
            raise ProblemError(AI_UNAVAILABLE) from None
        except UserError, ImportError, ValueError, OpenAIError:
            charged = usage.total_tokens
            raise ProblemError(AI_UNAVAILABLE) from None
        except AgentRunError, TimeoutError:
            charged = usage.total_tokens or charged
            raise ProblemError(AI_UNAVAILABLE) from None
        finally:
            async with self._sessions.begin() as session:
                await settle(session, settings, reservation, charged)


async def _generate(
    model_name: str, masked: tuple[str, ...], usage: RunUsage, output_tokens: int
) -> str:
    agent = Agent(infer_model(model_name), retries=0)
    agent.instrument = False
    settings = OpenAIResponsesModelSettings(
        max_tokens=output_tokens, max_retries=0, openai_store=False
    )
    result = await agent.run(
        masked[0],
        instructions=masked[1] or None,
        usage=usage,
        usage_limits=UsageLimits(request_limit=1),
        model_settings=settings,
    )
    return result.output


async def _embed(
    model_name: str, text: str, input_type: Literal["query", "document"]
) -> EmbeddingResult:
    # The OpenAI embeddings adapter calls its SDK directly and has no
    # per-request retry setting. Ensure one reservation buys one request.
    client: AsyncOpenAI | None = None

    def provider_factory(provider: str) -> Provider[Any]:
        nonlocal client
        if provider != "openai":
            raise UserError("The configured embedding provider is unsupported")
        client = AsyncOpenAI(max_retries=0)
        return OpenAIProvider(openai_client=client)

    try:
        model = infer_embedding_model(model_name, provider_factory=provider_factory)
        return await Embedder(model, instrument=False).embed(
            text, input_type=input_type
        )
    finally:
        if client is not None:
            await client.close()
