"""The only caller of AI providers, for both text and embedding requests."""

import asyncio
from collections.abc import AsyncGenerator, AsyncIterator, Sequence
from contextlib import AsyncExitStack, asynccontextmanager
from dataclasses import dataclass
from typing import Any, Literal, overload
from uuid import UUID

from anyio import CancelScope
from openai import AsyncOpenAI, OpenAIError
from pydantic_ai import Agent, Embedder
from pydantic_ai.embeddings import EmbeddingResult, infer_embedding_model
from pydantic_ai.exceptions import (
    AgentRunError,
    ModelHTTPError,
    UserError,
)
from pydantic_ai.messages import (
    ModelMessage,
    ModelRequest,
    ModelResponse,
    TextPart,
    UserPromptPart,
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
from campus.modules.ai.privacy import Pseudonyms, pseudonymize
from campus.modules.ai.problems import AI_CONSENT_REQUIRED, AI_UNAVAILABLE
from campus.modules.ai.usage import Reservation, reserve, settle
from campus.modules.identity import ai_provider_allowed, lock_consent_state


@dataclass(frozen=True, slots=True)
class Embedding:
    model: str
    vector: Sequence[float]


@dataclass(frozen=True, slots=True)
class _Text:
    prompt: str
    instructions: str = ""
    history: tuple[tuple[str, str], ...] = ()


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


@dataclass(frozen=True, slots=True)
class TextDone:
    tokens: int


@dataclass(slots=True)
class _Prepared:
    model: str
    masked: tuple[str, ...]
    aliases: Pseudonyms
    reservation: Reservation
    usage: RunUsage
    history: list[ModelMessage]
    charged: int | None = None

    @property
    def billed_tokens(self) -> int:
        return self.usage.total_tokens or self.reservation.tokens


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
        async with self._prepare(user_id, call) as prepared:
            timeout = _provider_timeout(call, self._settings)
            prepared.charged = prepared.reservation.tokens
            async with asyncio.timeout(timeout):
                if isinstance(call, _Embed):
                    result = await _embed(
                        prepared.model, prepared.masked[0], call.input_type
                    )
                    prepared.charged = (
                        result.usage.total_tokens or prepared.reservation.tokens
                    )
                    if len(result.embeddings) != 1 or not result.embeddings[0]:
                        raise ProblemError(AI_UNAVAILABLE)
                    return Embedding(prepared.model, result.embeddings[0])
                result_text = await _generate(
                    prepared.model,
                    prepared.masked,
                    prepared.usage,
                    prepared.reservation.output_tokens,
                )
                prepared.charged = prepared.billed_tokens
                return prepared.aliases.restore(result_text)

    async def stream_text(
        self,
        user_id: UUID,
        prompt: str,
        *,
        instructions: str,
        history: tuple[tuple[str, str], ...],
    ) -> AsyncGenerator[str | TextDone]:
        """Stream restored text and report final usage after settling the quota."""
        async with self._prepare(
            user_id, _Text(prompt, instructions, history)
        ) as prepared:
            deadline = asyncio.get_running_loop().time() + self._settings.ai_timeout
            pending = ""
            async with AsyncExitStack() as stack:
                async with asyncio.timeout_at(deadline):
                    # An interrupted provider call may still be billable.
                    prepared.charged = prepared.reservation.tokens
                    response = await stack.enter_async_context(
                        _agent(prepared.model).run_stream(
                            prepared.masked[0],
                            instructions=prepared.masked[1] or None,
                            message_history=prepared.history,
                            usage=prepared.usage,
                            usage_limits=UsageLimits(request_limit=1),
                            model_settings=_model_settings(
                                prepared.reservation.output_tokens
                            ),
                        )
                    )
                fragments = response.stream_text(delta=True, debounce_by=None)
                while True:
                    async with asyncio.timeout_at(deadline):
                        chunk = await anext(fragments, None)
                    if chunk is None:
                        break
                    text, pending = prepared.aliases.restore_fragment(pending + chunk)
                    if text:
                        yield text
                if response.response.state != "complete":
                    raise ProblemError(AI_UNAVAILABLE)
                if pending:
                    yield prepared.aliases.restore(pending)
            prepared.charged = prepared.billed_tokens
            done = TextDone(prepared.charged)
        yield done

    @asynccontextmanager
    async def _prepare(
        self, user_id: UUID, call: _Text | _Embed
    ) -> AsyncIterator[_Prepared]:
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
                else (
                    call.prompt,
                    call.instructions,
                    *(text for pair in call.history for text in pair),
                )
            )
            masked, aliases = await pseudonymize(session, inputs)
            history, history_cost = _model_history(masked[2:], settings)
            # UTF-8 bytes plus envelope overhead conservatively estimate input.
            estimated = sum(len(value.encode()) for value in masked[:2]) + history_cost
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

        prepared = _Prepared(
            model_name, masked, aliases, reservation, RunUsage(), history
        )
        try:
            async with self._sessions.begin() as session:
                if not (await policy_row(session, lock="read")).enabled:
                    raise ProblemError(AI_UNAVAILABLE)
                # Recheck after committing the reservation. Keep publication
                # and revocation blocked while data is in flight.
                await self._check_consent(session, user_id)
                yield prepared
        except ModelHTTPError:
            prepared.charged = prepared.usage.total_tokens
            raise ProblemError(AI_UNAVAILABLE) from None
        except UserError, ImportError, ValueError, OpenAIError:
            prepared.charged = prepared.usage.total_tokens
            raise ProblemError(AI_UNAVAILABLE) from None
        except AgentRunError, TimeoutError:
            prepared.charged = prepared.usage.total_tokens or prepared.charged
            raise ProblemError(AI_UNAVAILABLE) from None
        finally:
            with CancelScope(shield=True):
                async with self._sessions.begin() as session:
                    await settle(session, settings, reservation, prepared.charged)


def _model_history(
    masked: tuple[str, ...], settings: Settings
) -> tuple[list[ModelMessage], int]:
    history: list[ModelMessage] = []
    cost = 0
    for prompt, answer in zip(masked[::2], masked[1::2], strict=True):
        pair_cost = (
            len(prompt.encode())
            + len(answer.encode())
            + 2 * settings.ai_prompt_overhead_tokens
        )
        if (
            len(history) + 2 > settings.assistant_context_messages
            or cost + pair_cost > settings.assistant_context_tokens
        ):
            break
        history[:0] = [
            ModelRequest(parts=[UserPromptPart(prompt)]),
            ModelResponse(parts=[TextPart(answer)]),
        ]
        cost += pair_cost
    return history, cost


def _agent(model_name: str) -> Agent[None, str]:
    agent = Agent(infer_model(model_name), retries=0)
    agent.instrument = False
    return agent


def _model_settings(output_tokens: int) -> OpenAIResponsesModelSettings:
    return OpenAIResponsesModelSettings(
        max_tokens=output_tokens, max_retries=0, openai_store=False
    )


async def _generate(
    model_name: str, masked: tuple[str, ...], usage: RunUsage, output_tokens: int
) -> str:
    result = await _agent(model_name).run(
        masked[0],
        instructions=masked[1] or None,
        usage=usage,
        usage_limits=UsageLimits(request_limit=1),
        model_settings=_model_settings(output_tokens),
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
