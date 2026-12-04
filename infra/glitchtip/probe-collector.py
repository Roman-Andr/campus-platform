"""GlitchTip v7.0 fixture and assertions, run by Django on the disposable stack."""

import json
import os
import time
from copy import copy
from datetime import UTC, datetime, timedelta
from unittest.mock import patch
from uuid import UUID, uuid4

from django.conf import settings
from django.core.management import call_command
from django.db import connection
from django.utils.timezone import now

from apps.issue_events.models import IssueEvent
from apps.organizations_ext.models import Organization
from apps.projects.models import Project, ProjectKey
from glitchtip.partition_manager import PartitionManager, UUID7Helper

PUBLIC_EVENT = UUID("86c5c08c-4bc4-48a8-a71d-eaeab97ed696")
CORRELATION = {
    "api": UUID("a57e100934a0463aae2c195dcf4ef3ca"),
    "worker": UUID("acdae491fc324212935933f5e74ab62f"),
}


def project_key():
    return ProjectKey.objects.get(project__name="Campus reporting check")


def verify_events():
    for _ in range(45):
        events = list(IssueEvent.objects.select_related("release"))
        by_process = {event.tags.get("process"): event for event in events}
        if {"api", "worker", "scheduler"} <= by_process.keys() and any(
            event.event_id == PUBLIC_EVENT for event in events
        ):
            break
        time.sleep(1)
    else:
        raise AssertionError(f"Missing collected events, stored processes: {by_process.keys()}")

    for process in ("api", "worker", "scheduler"):
        event = by_process[process]
        assert event.release.version == "campus-reporting-check"
        assert event.data["environment"] == "test"
        assert UUID(event.tags["correlation_id"]) == CORRELATION.get(process, event.event_id)
        assert event.data["exception"]["values"][-1]["type"] == "ValueError"
        payload = json.dumps([event.data, event.tags, event.title])
        for private in ("A Student", "student@example.invalid", "smoke-cookie-secret"):
            assert private not in payload, f"Unexpected private field in {process} event"

    return by_process["api"]


def verify_retention():
    assert settings.GLITCHTIP_EVENT_RETENTION_DAYS == 30
    fresh = verify_events()
    midnight = now().replace(hour=0, minute=0, second=0, microsecond=0)
    expired_day = midnight - timedelta(days=32)
    table = IssueEvent._meta.db_table
    PartitionManager().create_partitions_for_date_range(
        table, expired_day, expired_day + timedelta(days=1), "DAY",
        hash_column="organization_id", key_type="uuid7",
    )
    expired = copy(fresh)
    expired.id = UUID7Helper.from_datetime(expired_day)
    expired.event_id = uuid4()
    expired.timestamp = expired_day
    expired.save(force_insert=True)

    # At 29 days, the historic event must survive. Advance the maintenance
    # clock three days and use the same management command as the scheduler.
    with patch("glitchtip.partition_manager.datetime", wraps=datetime) as clock:
        clock.now.return_value = midnight - timedelta(days=3)
        call_command("maintain_partitions")
        assert IssueEvent.objects.filter(pk=expired.pk).exists()
        clock.now.return_value = midnight
        call_command("maintain_partitions")

    assert not IssueEvent.objects.filter(pk=expired.pk).exists()
    assert IssueEvent.objects.filter(pk=fresh.pk).exists()


match os.environ["PROBE_ACTION"]:
    case "setup":
        with connection.cursor() as cursor:
            cursor.execute("SELECT current_database(), current_user")
            assert cursor.fetchone() == ("campus_glitchtip", "campus_glitchtip")
        org = Organization.objects.create(name="Campus reporting check")
        Project.objects.create(organization=org, name="Campus reporting check")
        print(project_key().get_dsn())
    case "verify":
        verify_events()
    case "retention":
        verify_retention()
    case "restart":
        assert project_key().is_active
        verify_events()
    case _:
        raise ValueError("Unknown probe action")
