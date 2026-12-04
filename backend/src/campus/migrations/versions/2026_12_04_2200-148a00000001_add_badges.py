"""Create and seed the badge catalog and store unique awards."""

import sqlalchemy as sa
from alembic import op

revision = "148a00000001"
down_revision = "129a00000001"
branch_labels = None
depends_on = None

BADGES = (
    (
        "first_step",
        "First Step",
        "Первый шаг",
        "Complete your first interaction.",
        "Завершите первое взаимодействие.",
    ),
    (
        "generous_hand",
        "Generous Hand",
        "Щедрая рука",
        "Give away items from your listings.",
        "Передавайте вещи из своих объявлений «отдам».",
    ),
    (
        "mentor",
        "Mentor",
        "Наставник",
        "Teach skill lessons.",
        "Проводите занятия по навыкам.",
    ),
    (
        "lifelong_student",
        "Lifelong Student",
        "Вечный студент",
        "Attend skill lessons.",
        "Посещайте занятия по навыкам.",
    ),
    (
        "helping_hand",
        "Helping Hand",
        "Выручил",
        "Fulfil requests for help.",
        "Выполняйте запросы о помощи.",  # noqa: RUF001 - Russian text
    ),
    (
        "organizer",
        "Organizer",
        "Организатор",
        "Host events with at least {attendees} checked-in attendees each.",
        "Проводите мероприятия, на каждом из которых отметилось не менее "
        "{attendees} участников.",
    ),
    (
        "group_buyer",
        "Group Buyer",
        "Закупщик",
        "Organize completed group purchases.",
        "Доводите совместные закупки до завершения.",
    ),
    (
        "ride_sharer",
        "Ride Sharer",
        "Попутчик",
        "Complete shared rides.",
        "Участвуйте в завершённых совместных поездках.",
    ),
    (
        "good_find",
        "Good Find",
        "Добрая находка",
        "Return a lost item to its owner.",
        "Верните найденную вещь владельцу.",
    ),
    (
        "reliable",
        "Reliable",
        "Надёжный",
        "Complete interactions without any counted no-shows.",
        "Завершайте взаимодействия без засчитанных неявок.",
    ),
)


def upgrade() -> None:
    catalog = op.create_table(
        "reputation_badge",
        sa.Column("code", sa.String(32), primary_key=True),
        sa.Column("name_en", sa.Text(), nullable=False),
        sa.Column("name_ru", sa.Text(), nullable=False),
        sa.Column("description_en", sa.Text(), nullable=False),
        sa.Column("description_ru", sa.Text(), nullable=False),
    )
    fields = ("code", "name_en", "name_ru", "description_en", "description_ru")
    op.bulk_insert(catalog, [dict(zip(fields, badge, strict=True)) for badge in BADGES])
    op.create_table(
        "reputation_user_badge",
        sa.Column(
            "user_id",
            sa.Uuid(),
            sa.ForeignKey("identity_user.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column(
            "badge_code",
            sa.String(32),
            sa.ForeignKey("reputation_badge.code"),
            primary_key=True,
        ),
        sa.Column("awarded_at", sa.DateTime(timezone=True), nullable=False),
    )


def downgrade() -> None:
    op.drop_table("reputation_user_badge")
    op.drop_table("reputation_badge")
