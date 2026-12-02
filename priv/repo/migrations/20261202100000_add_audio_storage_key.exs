defmodule Qrstorage.Repo.Migrations.AddAudioStorageKey do
  use Ecto.Migration

  def change do
    alter table(:qrcodes) do
      add :audio_storage_key, :uuid
    end

    create unique_index(:qrcodes, [:audio_storage_key])
  end
end
