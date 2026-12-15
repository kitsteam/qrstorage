defmodule Qrstorage.Services.QrCodeService do
  alias Qrstorage.QrCodes
  alias Qrstorage.QrCodes.QrCode
  alias Qrstorage.Repo
  alias Qrstorage.Services.RecordingService
  alias Qrstorage.Services.StorageService
  alias Qrstorage.Services.TtsService
  alias Qrstorage.Services.RateLimitingService

  use Gettext, backend: QrstorageWeb.Gettext

  require Logger

  def create_qr_code(qr_code_params) do
    qr_code_params = qr_code_params |> convert_deltas()

    case QrCodes.create_qr_code(qr_code_params) do
      {:ok, %QrCode{} = qr_code} ->
        case handle_types(qr_code, qr_code_params) do
          {:error, error_message} ->
            # delete qr code and show error
            Logger.error(
              "deleting qr code after creation, because the audio part could not be saved: #{error_message} #{qr_code.language} #{qr_code.voice}"
            )

            Repo.delete(qr_code)
            {:error, QrCodes.change_qr_code(%QrCode{}), error_message}

          {:ok, qr_code_with_audio} ->
            {:ok, qr_code_with_audio}
        end

      {:error, %Ecto.Changeset{} = changeset} ->
        {:error, changeset}
    end
  end

  defp convert_deltas(qr_code_params) do
    # we need to convert the deltas to json:
    deltas_json =
      case Jason.decode(Map.get(qr_code_params, "deltas", "")) do
        {:ok, deltas_json} -> deltas_json
        {:error, _} -> %{}
      end

    qr_code_params = Map.put(qr_code_params, "deltas", deltas_json)
    qr_code_params
  end

  defp handle_audio_qr_code(%QrCode{} = qr_code) do
    if RateLimitingService.allow?(qr_code) do
      # always add translation and get audio:
      case add_translation(qr_code) do
        {:error, error_message} ->
          {:error, error_message}

        {:ok, qr_code_with_translation} ->
          if qr_code.tts do
            add_tts(qr_code_with_translation)
          else
            {:ok, qr_code_with_translation}
          end
      end
    else
      {:error, gettext("Rate limit reached.")}
    end
  end

  defp handle_recording_qr_code(qr_code, qr_code_params) do
    # add recording to code:
    add_recording(qr_code, qr_code_params)
  end

  defp add_translation(%QrCode{} = qr_code) do
    Qrstorage.Services.TranslationService.add_translation(qr_code)
  end

  defp handle_types(qr_code, qr_code_params) do
    case qr_code.content_type do
      :audio -> handle_audio_qr_code(qr_code)
      :recording -> handle_recording_qr_code(qr_code, qr_code_params)
      _ -> {:ok, qr_code}
    end
  end

  defp add_recording(qr_code, qr_code_params) do
    case RecordingService.extract_recording_from_params(qr_code_params) do
      {:ok, audio_file, audio_file_type} ->
        key = StorageService.generate_storage_key()

        case StorageService.store_recording(key, audio_file, audio_file_type) do
          {:ok} ->
            save_storage_key(qr_code, key)

          {:error, error_message} ->
            Logger.error("Audio file not stored: #{qr_code.id} Error: #{error_message}")
            {:error, gettext("Qr code recording not extracted")}
        end

      _ ->
        {:error, gettext("Qr code recording not extracted")}
    end
  end

  # the link between qr code and audio file is only kept in the database:
  defp save_storage_key(qr_code, key) do
    case Repo.update(QrCode.changeset_with_audio_storage_key(qr_code, key)) do
      {:ok, updated_qr_code} ->
        {:ok, updated_qr_code}

      {:error, _changeset} ->
        Logger.error("Audio storage key not saved: #{qr_code.id}")
        {:error, gettext("Qr code recording not extracted")}
    end
  end

  defp add_tts(qr_code) do
    case TtsService.text_to_audio(qr_code) do
      {:ok, audio_file, audio_file_type} ->
        key = StorageService.generate_storage_key()

        case StorageService.store_tts(key, audio_file, audio_file_type) do
          {:ok} ->
            save_storage_key(qr_code, key)

          {:error, error_message} ->
            Logger.error("Audio file not stored: #{qr_code.id} Error: #{error_message}")
            {:error, gettext("Qr code tts not stored")}
        end

      {:error, _} ->
        {:error, gettext("Qr code tts not stored")}
    end
  end
end
