defmodule Qrstorage.Repo.Migrations.BackfillAudioStorageKeys do
  use Ecto.Migration

  # Moves existing audio files in the object storage to random storage keys (see docs/adr/0003).
  # No ddl transaction: the key of each qr code is committed right after its file has been moved, so a
  # failed run can simply be repeated and continues where it stopped.
  @disable_ddl_transaction true

  def up do
    # the app is not started when migrations run in a release, so we start what the object storage client needs:
    {:ok, _} = Application.ensure_all_started(:ex_aws)
    {:ok, _} = Application.ensure_all_started(:hackney)

    %{migrated: migrated, failed: failed} = Qrstorage.Services.AudioStorageKeyBackfill.run()

    if failed > 0 do
      # fail loudly would block the deployment for files that are missing in the bucket. They are logged per qr code.
      IO.puts("Audio storage key backfill: #{migrated} migrated, #{failed} failed (see log)")
    end
  end

  def down, do: :ok
end
