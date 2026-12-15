defmodule QrstorageWeb.QrCodeControllerTest do
  use QrstorageWeb.ConnCase
  use Qrstorage.StorageCase
  use Qrstorage.RateLimitingCase

  alias Qrstorage.QrCodes
  alias Qrstorage.QrCodes.QrCode
  alias Qrstorage.Repo

  import Mox
  setup :verify_on_exit!
  import ExUnit.CaptureLog

  @create_attrs %{
    text: "some text",
    delete_after_months: 1,
    deltas: "{\"ops\":[{\"insert\":\"Assad\\n\"}]}",
    language: nil,
    content_type: "text",
    dots_type: "dots",
    voice: nil,
    hp: nil,
    tts: nil
  }

  @invalid_attrs %{text: nil, language: nil, content_type: "text"}
  @fixture_attrs %{
    text: "some text",
    language: nil,
    content_type: "text",
    dots_type: "dots",
    voice: nil,
    translated_text: nil,
    tts: false,
    audio_file_type: nil
  }

  def fixture(attrs) do
    {:ok, qr_code} = QrCodes.create_qr_code(attrs)
    qr_code
  end

  describe "new qr_code" do
    test "renders form", %{conn: conn} do
      conn = get(conn, Routes.qr_code_path(conn, :new))
      assert html_response(conn, 200) =~ "form action=\"/qrcodes\""
    end
  end

  describe "create qr_code" do
    test "redirects to show when data is valid", %{conn: conn} do
      conn = post(conn, Routes.qr_code_path(conn, :create), qr_code: @create_attrs)

      assert %{id: id} = redirected_params(conn)
      assert redirected_to(conn) == Routes.qr_code_path(conn, :download, id)

      conn = get(conn, Routes.qr_code_path(conn, :show, id))
      assert html_response(conn, 200) =~ @create_attrs.text
    end

    test "renders errors when data is invalid", %{conn: conn} do
      conn = post(conn, Routes.qr_code_path(conn, :create), qr_code: @invalid_attrs)
      assert html_response(conn, 200) =~ "Oops, something went wrong"
    end

    test "uses 0 months as the delete after months date for links", %{conn: conn} do
      link_attrs = %{@create_attrs | delete_after_months: 0, content_type: "link", text: "https://kits.blog"}

      conn = post(conn, Routes.qr_code_path(conn, :create), qr_code: link_attrs)
      assert %{id: id} = redirected_params(conn)

      qr_code = QrCode |> Repo.get!(id)
      assert qr_code.delete_after_months == 0
    end

    test "renders rate limit error when rate limit is reached", %{conn: conn} do
      audio_attrs = %{@create_attrs | content_type: "audio", language: "de", voice: "female", tts: "true"}

      with_rate_limit_set_to(0, fn ->
        {conn, _logs} =
          with_log(fn ->
            post(conn, Routes.qr_code_path(conn, :create), qr_code: audio_attrs)
          end)

        # The flash message should be set
        assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Rate limit reached."
        assert html_response(conn, 200) =~ "Rate limit reached"
      end)
    end
  end

  describe "honeypot create qr_code" do
    test "does not create qr_code when honeypot is set", %{conn: conn} do
      honeypot_set_attrs = %{@create_attrs | hp: "set"}
      conn = post(conn, Routes.qr_code_path(conn, :create), qr_code: honeypot_set_attrs)
      assert html_response(conn, 200) =~ "Oops, something went wrong"
    end
  end

  describe "create audio qr_code" do
    test "audio code is successfully created", %{conn: conn} do
      mock_file_content = "audio binary"

      Qrstorage.Services.Tts.TextToSpeechApiServiceMock
      |> expect(:text_to_audio, fn _text, _language, _voice ->
        {:ok, mock_file_content}
      end)

      Qrstorage.Services.Translate.TranslateApiServiceMock
      |> expect(:translate, fn _text, _language ->
        {:ok, "translated text"}
      end)

      test_pid = self()

      Qrstorage.Services.ObjectStorage.ObjectStorageServiceMock
      |> expect(:put_object, fn _bucket_name, bucket_path, _file, _opts ->
        assert bucket_path =~
                 ~r/^audio\/tts\/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\.mp3$/

        # this regex matches audio/tts/<uuid>.mp3
        send(test_pid, {:stored_path, bucket_path})
        {:ok, %{status_code: 200, body: mock_file_content}}
      end)

      audio_attrs = %{@create_attrs | content_type: "audio", language: "de", voice: "male", tts: "true"}

      conn = post(conn, Routes.qr_code_path(conn, :create), qr_code: audio_attrs)
      assert %{id: id} = redirected_params(conn)
      qr_code = QrCode |> Repo.get!(id)
      # this field has been used in the past, but is no longer used
      assert qr_code.audio_file == nil

      # the file is stored under a random key that is only linked to the qr code in the database:
      assert_received {:stored_path, stored_path}
      assert qr_code.audio_storage_key != nil
      assert qr_code.audio_storage_key != qr_code.id
      assert stored_path == "audio/tts/#{qr_code.audio_storage_key}.mp3"
      refute stored_path =~ qr_code.id
    end

    test "audio qr codes are always translated to different language", %{conn: conn} do
      audio_binary = "audio_binary"
      translated_file_content = "translated text"

      Qrstorage.Services.Tts.TextToSpeechApiServiceMock
      |> expect(:text_to_audio, fn text, _language, _voice ->
        assert text == translated_file_content
        {:ok, audio_binary}
      end)

      Qrstorage.Services.Translate.TranslateApiServiceMock
      |> expect(:translate, fn _text, _language ->
        {:ok, translated_file_content}
      end)

      mockStorageServicePutObjectSuccess(audio_binary)

      audio_attrs = %{
        @create_attrs
        | content_type: "audio",
          language: "de",
          voice: "male",
          tts: "true"
      }

      conn = post(conn, Routes.qr_code_path(conn, :create), qr_code: audio_attrs)
      assert %{id: _id} = redirected_params(conn)
    end

    test "text qr codes are never translated to different language", %{conn: conn} do
      conn = post(conn, Routes.qr_code_path(conn, :create), qr_code: @create_attrs)
      assert %{id: id} = redirected_params(conn)
      qr_code = QrCode |> Repo.get!(id)
      assert qr_code.translated_text == nil
      assert qr_code.audio_file == nil
    end

    test "translate is able to handle text longer than 255 chars", %{conn: conn} do
      translated_text = String.duplicate("a", 260)
      audio_binary = "audio binary"

      Qrstorage.Services.Tts.TextToSpeechApiServiceMock
      |> expect(:text_to_audio, fn text, _language, _voice ->
        assert text == translated_text
        {:ok, audio_binary}
      end)

      Qrstorage.Services.Translate.TranslateApiServiceMock
      |> expect(:translate, fn _text, _language ->
        {:ok, translated_text}
      end)

      mockStorageServicePutObjectSuccess(audio_binary)

      audio_attrs = %{
        @create_attrs
        | content_type: "audio",
          language: "de",
          voice: "male",
          tts: "true"
      }

      conn = post(conn, Routes.qr_code_path(conn, :create), qr_code: audio_attrs)
      assert %{id: _id} = redirected_params(conn)
    end
  end

  describe "show qr_code" do
    setup [:create_audio_qr_code, :create_link_qr_code, :create_translated_audio_qr_code]

    test "hides text for audio files by default", %{conn: conn, audio_qr_code: audio_qr_code} do
      conn = get(conn, Routes.qr_code_path(conn, :show, audio_qr_code.id))
      assert !(html_response(conn, 200) =~ audio_qr_code.text)
    end

    test "doesnt hide text for audio files with hide_text set to false", %{
      conn: conn,
      audio_qr_code: audio_qr_code
    } do
      audio_qr_code
      |> QrCode.changeset(%{hide_text: false})
      |> Repo.update!()

      conn = get(conn, Routes.qr_code_path(conn, :show, audio_qr_code.id))
      assert html_response(conn, 200) =~ audio_qr_code.text
    end

    test "that links redirect to the default page", %{
      conn: conn,
      link_qr_code: link_qr_code
    } do
      conn = get(conn, Routes.qr_code_path(conn, :show, link_qr_code.id))
      assert html_response(conn, 302) =~ "<a href=\"/\">"
    end

    test "that codes with translated text prefer the translation", %{
      conn: conn,
      translated_audio_qr_code: translated_audio_qr_code
    } do
      conn = get(conn, Routes.qr_code_path(conn, :show, translated_audio_qr_code.id))
      response = html_response(conn, 200)
      assert response =~ translated_audio_qr_code.translated_text
      assert !(response =~ translated_audio_qr_code.text)
    end

    test "shows hint that text was translated for translated codes", %{
      conn: conn,
      translated_audio_qr_code: translated_audio_qr_code
    } do
      conn = get(conn, Routes.qr_code_path(conn, :show, translated_audio_qr_code.id))
      assert html_response(conn, 200) =~ "Text was automatically translated"
    end

    test "shows no hint that text was translated for not translated codes", %{
      conn: conn,
      audio_qr_code: audio_qr_code
    } do
      conn = get(conn, Routes.qr_code_path(conn, :show, audio_qr_code.id))
      assert !(html_response(conn, 200) =~ "Text was automatically translated")
    end

    test "updates last_accessed_at date every time show is called", %{conn: conn, audio_qr_code: audio_qr_code} do
      # overwrite last_access_data, otherwise the precision (seconds) is not fine enough to measure the change
      last_access_date = DateTime.truncate(Timex.shift(Timex.now(), seconds: -1), :second)
      Repo.update!(Ecto.Changeset.change(audio_qr_code, %{last_accessed_at: last_access_date}))

      # this should update last_accessed_at
      get(conn, Routes.qr_code_path(conn, :show, audio_qr_code.id))

      audio_qr_code = QrCodes.get_qr_code!(audio_qr_code.id)

      assert last_access_date < audio_qr_code.last_accessed_at
    end
  end

  describe "preview qr_code" do
    setup [
      :create_text_qr_code,
      :create_audio_qr_code,
      :create_link_qr_code,
      :create_translated_audio_qr_code
    ]

    test "that audio qr codes show a preview", %{conn: conn, audio_qr_code: audio_qr_code} do
      conn = get(conn, Routes.qr_code_path(conn, :preview, audio_qr_code.id))
      assert html_response(conn, 200) =~ "/qrcodes/download/"
    end

    test "that translated audio qr codes show a hint that they were translated", %{
      conn: conn,
      translated_audio_qr_code: translated_audio_qr_code
    } do
      conn = get(conn, Routes.qr_code_path(conn, :preview, translated_audio_qr_code.id))
      assert html_response(conn, 200) =~ "Text was automatically translated"
    end

    test "that non-translated audio qr codes do not show a hint that they were translated", %{
      conn: conn,
      audio_qr_code: audio_qr_code
    } do
      conn = get(conn, Routes.qr_code_path(conn, :preview, audio_qr_code.id))
      assert !(html_response(conn, 200) =~ "Text was automatically translated")
    end

    test "that text qr codes show a preview", %{conn: conn, text_qr_code: text_qr_code} do
      conn = get(conn, Routes.qr_code_path(conn, :preview, text_qr_code.id))
      assert html_response(conn, 200) =~ text_qr_code.text
    end

    test "that links redirect to the default page", %{
      conn: conn,
      link_qr_code: link_qr_code
    } do
      conn = get(conn, Routes.qr_code_path(conn, :preview, link_qr_code.id))
      assert html_response(conn, 302) =~ "<a href=\"/\">"
    end
  end

  describe "download qr_code" do
    setup [:create_audio_qr_code, :create_link_qr_code, :create_text_qr_code]

    test "that qr codes with type link contain the url directly", %{
      conn: conn,
      link_qr_code: link_qr_code
    } do
      conn = get(conn, Routes.qr_code_path(conn, :download, link_qr_code.id))
      assert html_response(conn, 200) =~ "data-url=\"" <> link_qr_code.text
    end

    test "that qr codes with type audio contain the url to qrstorage", %{
      conn: conn,
      audio_qr_code: audio_qr_code
    } do
      conn = get(conn, Routes.qr_code_path(conn, :download, audio_qr_code.id))

      assert html_response(conn, 200) =~
               "data-url=\"" <> Routes.qr_code_url(conn, :show, audio_qr_code.id)
    end

    test "that qr codes with type text contain the url to qrstorage", %{
      conn: conn,
      text_qr_code: text_qr_code
    } do
      conn = get(conn, Routes.qr_code_path(conn, :download, text_qr_code.id))

      assert html_response(conn, 200) =~
               "data-url=\"" <> Routes.qr_code_url(conn, :show, text_qr_code.id)
    end
  end

  describe "delete qr_code" do
    setup [:create_text_qr_code]

    test "that delete qr_code deletes a qr_code by admin_url_id", %{
      conn: conn,
      text_qr_code: text_qr_code
    } do
      assert Repo.get(QrCode, text_qr_code.id) != nil

      delete(conn, Routes.qr_code_path(conn, :delete, text_qr_code.admin_url_id))

      assert Repo.get(QrCode, text_qr_code.id) == nil
    end

    test "that delete qr_code does not deletes a qr_code by its id", %{
      conn: conn,
      text_qr_code: text_qr_code
    } do
      assert Repo.get(QrCode, text_qr_code.id) != nil

      assert_raise Ecto.NoResultsError, fn ->
        delete(conn, Routes.qr_code_path(conn, :delete, text_qr_code.id))
      end

      assert Repo.get(QrCode, text_qr_code.id) != nil
    end
  end

  describe "admin" do
    setup [:create_text_qr_code]

    test "that the admin page contains a delete button", %{conn: conn, text_qr_code: text_qr_code} do
      conn = get(conn, Routes.qr_code_path(conn, :admin, text_qr_code.admin_url_id))

      assert html_response(conn, 200) =~
               "data-method=\"delete\" data-to=\"/qrcodes/delete/#{text_qr_code.admin_url_id}"
    end
  end

  defp audio_path(conn, qr_code, token \\ nil) do
    token = token || QrstorageWeb.AudioToken.sign(@endpoint, qr_code.id)
    Routes.qr_code_path(conn, :audio_file, qr_code.id, t: token)
  end

  describe "audio_file access control" do
    setup [:create_audio_qr_code]

    test "403 without a token", %{conn: conn, audio_qr_code: qr} do
      conn = get(conn, Routes.qr_code_path(conn, :audio_file, qr.id))
      assert conn.status == 403
    end

    test "403 with an invalid token", %{conn: conn, audio_qr_code: qr} do
      conn = get(conn, audio_path(conn, qr, "garbage"))
      assert conn.status == 403
    end

    test "403 with a token for a different qr code", %{conn: conn, audio_qr_code: qr} do
      token = QrstorageWeb.AudioToken.sign(@endpoint, Ecto.UUID.generate())
      conn = get(conn, audio_path(conn, qr, token))
      assert conn.status == 403
    end

    test "403 with an expired token", %{conn: conn, audio_qr_code: qr} do
      token =
        Phoenix.Token.sign(@endpoint, "audio_file", qr.id, signed_at: System.system_time(:second) - 7200)

      conn = get(conn, audio_path(conn, qr, token))
      assert conn.status == 403
    end

    test "403 when sec-fetch-dest is not allowed", %{conn: conn, audio_qr_code: qr} do
      conn = conn |> put_req_header("sec-fetch-dest", "iframe") |> get(audio_path(conn, qr))
      assert conn.status == 403
    end

    test "403 when sec-fetch-site is cross-site", %{conn: conn, audio_qr_code: qr} do
      conn = conn |> put_req_header("sec-fetch-site", "cross-site") |> get(audio_path(conn, qr))
      assert conn.status == 403
    end

    test "allows audio, empty and document destinations with a valid token", %{conn: conn, audio_qr_code: qr} do
      for dest <- ["audio", "empty", "document"] do
        mockStorageServiceGetFileSuccess("file content")

        result =
          conn
          |> put_req_header("sec-fetch-dest", dest)
          |> put_req_header("sec-fetch-site", "same-origin")
          |> get(audio_path(conn, qr))

        assert result.status == 200
      end
    end

    test "rendered show page contains tokenized audio urls", %{conn: conn, audio_qr_code: qr} do
      conn = get(conn, Routes.qr_code_path(conn, :show, qr.id))
      body = html_response(conn, 200)
      assert body =~ "/audio_file/#{qr.id}?t="
    end

    test "the audio url rendered in the player and the download link can be fetched", %{
      conn: conn,
      audio_qr_code: qr
    } do
      page = conn |> get(Routes.qr_code_path(conn, :show, qr.id)) |> html_response(200)

      [player_url] = Regex.run(~r/data-url="([^"]+)"/, page, capture: :all_but_first)
      [download_tag] = Regex.run(~r/<a[^>]*\sdownload[^>]*>/, page)
      [download_url] = Regex.run(~r/href="([^"]+)"/, download_tag, capture: :all_but_first)

      for url <- [player_url, download_url] do
        mockStorageServiceGetFileSuccess("file content")

        result =
          conn
          |> put_req_header("sec-fetch-dest", "audio")
          |> put_req_header("sec-fetch-site", "same-origin")
          |> get(url)

        assert result.status == 200
        assert result.resp_body == "file content"
      end
    end
  end

  describe "audio_file with audio code" do
    setup [:create_audio_qr_code]

    test "that audio codes can be downloaded when a file is present", %{conn: conn, audio_qr_code: audio_qr_code} do
      file = "file content"
      mockStorageServiceGetFileSuccess(file)

      conn = get(conn, audio_path(conn, audio_qr_code))

      assert conn.resp_body == file
      assert conn.resp_headers |> get_content_type == "audio/mp3"
    end

    test "that old audio codes do not use the object storage, but return the file from the database", %{
      conn: conn,
      audio_qr_code: audio_qr_code
    } do
      audio_qr_code =
        audio_qr_code
        |> QrCode.store_audio_file(%{audio_file: "file from database", audio_file_type: "audio/mp3"})
        |> Repo.update!()

      conn = get(conn, audio_path(conn, audio_qr_code))

      assert conn.resp_body == "file from database"
      assert conn.resp_headers |> get_content_type == "audio/mp3"
    end

    test "that the response is 404 when no file is found", %{conn: conn, audio_qr_code: audio_qr_code} do
      Qrstorage.Services.ObjectStorage.ObjectStorageServiceMock
      |> expect(:get_object, fn _bucket_name, _bucket_path ->
        {:error, {"file not found", 404, %{body: "response"}}}
      end)

      {result, _logs} =
        with_log(fn ->
          get(conn, audio_path(conn, audio_qr_code))
        end)

      assert result.status == 404
    end
  end

  describe "audio_file with recording" do
    setup [:create_recording_qr_code]

    test "that recording codes can be downloaded when a file is present", %{
      conn: conn,
      recording_qr_code: recording_qr_code
    } do
      file = "file content"
      mockStorageServiceGetFileSuccess(file)

      conn = get(conn, audio_path(conn, recording_qr_code))

      assert conn.resp_body == file
      assert conn.resp_headers |> get_content_type == "audio/webm"
    end
  end

  describe "audio_file with text code" do
    setup [:create_text_qr_code]

    test "that the response is 404 when the content type is not audio or recording", %{
      conn: conn,
      text_qr_code: text_qr_code
    } do
      conn = get(conn, audio_path(conn, text_qr_code))

      assert conn.status == 404
    end
  end

  defp create_recording_qr_code(_) do
    attrs = %{@fixture_attrs | content_type: "recording", text: "a", audio_file_type: "audio/webm"}
    recording_qr_code = fixture(attrs)

    %{recording_qr_code: recording_qr_code}
  end

  defp create_audio_qr_code(_) do
    attrs = %{@fixture_attrs | content_type: "audio", language: "de", voice: "female", tts: true}
    audio_qr_code = fixture(attrs)

    # we set translated_text to text, since this is what happens when deepl detects no difference between source and target language
    audio_qr_code =
      audio_qr_code
      |> QrCode.changeset(%{hide_text: audio_qr_code.hide_text})
      |> QrCode.changeset_with_translated_text(audio_qr_code.text)
      |> Repo.update!()

    %{audio_qr_code: audio_qr_code}
  end

  defp create_translated_audio_qr_code(context) do
    audio_qr_code = create_audio_qr_code(context)[:audio_qr_code]

    # set translation and make text visible:
    translated_audio_qr_code =
      audio_qr_code
      |> QrCode.changeset(%{hide_text: false})
      |> QrCode.changeset_with_translated_text("translated text")
      |> Repo.update!()

    %{translated_audio_qr_code: translated_audio_qr_code}
  end

  defp create_link_qr_code(_) do
    attrs = %{@fixture_attrs | content_type: "link", text: "https://kits.blog"}
    qr_code = fixture(attrs)

    %{link_qr_code: qr_code}
  end

  defp create_text_qr_code(_) do
    attrs = %{@fixture_attrs | content_type: "text", text: "some text"}
    qr_code = fixture(attrs)

    %{text_qr_code: qr_code}
  end
end
