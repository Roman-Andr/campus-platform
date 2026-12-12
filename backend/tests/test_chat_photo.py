"""Two-party chat photo delivery via the API, outbox and RustFS."""

from io import BytesIO
from uuid import UUID, uuid4

import httpx2
import pytest
from PIL import Image

from tests.test_chat import ROOT, create_chat, history
from tests.test_chat_dedup import send
from tests.test_listings import auth, borrower, owner, places, staff
from tests.test_photos import image, rustfs, storage, work
from tests.test_profile import Account

__all__ = ["auth", "borrower", "owner", "places", "rustfs", "staff", "storage"]


async def upload_chat_photo(owner: Account, chat_id: str) -> UUID:
    uploads = f"{ROOT}/{chat_id}/photo-uploads"
    api = owner.auth.client
    form = await api.post(
        uploads, headers={**owner.headers, "Idempotency-Key": str(uuid4())}
    )
    assert form.status_code == 201
    upload = form.json()
    file_id = upload["file"]["id"]
    async with httpx2.AsyncClient() as client:
        result = await client.post(
            upload["url"],
            data=upload["fields"],
            files={"file": ("photo.jpg", image(), "image/jpeg")},
        )
        assert result.status_code in (200, 204)
    complete = await api.post(
        f"{uploads}/{file_id}/complete",
        headers={**owner.headers, "Idempotency-Key": str(uuid4())},
    )
    assert complete.status_code == 202
    await work(owner)
    return UUID(file_id)


@pytest.mark.usefixtures("storage")
async def test_retry_delivers_one_chat_photo_to_recipient(
    owner: Account, borrower: Account, staff: Account
) -> None:
    chat = await create_chat(owner, borrower)
    assert chat.status_code == 201
    chat_id = chat.json()["id"]
    file_id = await upload_chat_photo(owner, chat_id)

    # Retry after a lost response, keeping only the client message ID stable.
    client_id = uuid4()

    async def submit() -> httpx2.Response:
        return await send(
            owner, chat_id, "Photo", client_id=client_id, photo_ids=[file_id]
        )

    sent = await submit()
    assert sent.status_code == 201
    retry = await submit()
    assert retry.status_code == 200
    assert retry.json()["id"] == sent.json()["id"]
    page = await history(borrower, chat_id)
    assert page.status_code == 200
    (message,) = page.json()["items"]
    assert message["id"] == sent.json()["id"]
    assert message["photo_ids"] == [str(file_id)]

    api = borrower.auth.client
    path = f"{ROOT}/{chat_id}/messages/{message['id']}/photos"
    assert (await api.get(path, headers=staff.headers)).status_code == 404
    response = await api.get(path, headers=borrower.headers)
    assert response.status_code == 200
    assert response.headers["Cache-Control"] == "private, no-store"
    (photo,) = response.json()["items"]
    assert photo["id"] == str(file_id)
    async with httpx2.AsyncClient() as client:
        for field in ("preview_url", "url"):
            downloaded = await client.get(photo[field])
            assert downloaded.status_code == 200
            with Image.open(BytesIO(downloaded.content)) as decoded:
                assert decoded.size == (100, 60)
                decoded.load()
