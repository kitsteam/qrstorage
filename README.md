# Qrstorage

Qr Codes that link to your server with sound and text information.

### Development

- **Important**: Before you start setting up the container, register an account with `DeepL` and `ReadSpeaker` to get the proper API keys for text to speech and translation features. Create a file called `docker-compose.override.yml`and create an override that mount these credentials into the container. Example:

```
services:
 app:
  environment:
   SECRET_KEY_BASE: "your secret key base"
```

Use this only for development and make sure not to commit the file to the repository or build a container with the file.

- Start the development environment with `docker compose up -d app`

- Enter the running container: `docker compose exec app bash`

- Get the latest elixir dependencies: `mix do deps.get, deps.compile`

- Get the latest node packages: `pnpm --dir assets install --frozen-lockfile` (pnpm is pinned via Corepack: `corepack enable`)

- Setup the database: `mix ecto.setup`

- Start the phoenix server: `mix phx.server`

- Go to http://localhost:4000

- Start developing

### Production

- `RELEASE_COOKIE` is required, the release does not start without it. Generate a secret value, e.g. with `openssl rand -hex 32`. In a cluster, all nodes need the same value.

### Localization

Currently, there are two language files available, german ("de") and english ("en"). To set the default_locale, you can set QR_DEFAULT_LOCALE. The default is german.

You can extract new strings to translate by running:

mix gettext.extract --merge

### Audio Recording Feature

To get the audio recording feature to work in local dev mode, a rustfs bucket needs to be set up locally. 
The admin ui is available at http://localhost:9001/ and the login data is set in docker-compose.yml. The default bucket name that needs to be created is qrstorage-dev. You can override that in docker-compose.yml as well.


### Content Security Policy

You can use a content security policy to restrict which resources are being loaded. The app is completely self contained, so you can use quite strict policies. For nginx, this would look like this:

```
 add_header Content-Security-Policy "default-src 'self'; script-src 'self' blob:; img-src 'self' data:; style-src 'self' 'unsafe-inline'; media-src 'self' blob:; connect-src blob:" always;
```

`unsafe-inline` is required for quilljs to work properly.

Watch out that this content security policy will block live reload in development mode!

### Image upload

It is possible to store images base 64 encoded in the database. Since this is not very efficient, this should not be used for large image sizes or for qr codes with a lot of traffic. The default limit for a text qr code is 2MB. To change this, change `QR_CODE_MAX_UPLOAD_LENGTH`. We automatically add a buffer to account for deltas as well as overhead.

### Verifying the image SBOM

Every release attaches a signed CycloneDX SBOM per platform image, such as
`qrstorage-linux-amd64.cdx.json`. The SBOM is configured in
`.github/sbom.json`. A fork gets no SBOM until it sets `images[].image` and
`supplier` there to its own values. Images built from a push to `main` have no
SBOM.

The SBOM lists:

- the packages of the runtime image
- the production Hex packages, Erlang/OTP and Elixir
- the production frontend packages

The image build writes the Hex packages to
`/usr/share/qrstorage/qrstorage-backend.cdx.json` with `mix sbom.cyclonedx`.
The build writes the frontend packages to `qrstorage-frontend.cdx.json` in the same
folder with `pnpm sbom`. The scan reads both files from the image. The SBOM
contains no email addresses.

List the platform image digests of a release:

```bash
docker buildx imagetools inspect ghcr.io/kitsteam/qrstorage:v<version>
```

Verify the attestation of one platform image:

```bash
gh attestation verify oci://ghcr.io/kitsteam/qrstorage@sha256:<platform digest> \
  --repo kitsteam/qrstorage \
  --predicate-type https://cyclonedx.org/bom \
  --signer-workflow kitsteam/qrstorage/.github/workflows/sbom.yml \
  --source-ref refs/tags/v<version>
```

Download the SBOMs of a release and scan one with Grype:

```bash
gh release download v<version> --repo kitsteam/qrstorage --pattern '*.cdx.json'
```

```bash
grype sbom:qrstorage-linux-amd64.cdx.json
```

### Additonal licence

The qrstorage [logo](https://thenounproject.com/icon/860830/) in this repo – created by [Hopkins](https://thenounproject.com/hopkins81) – is licenced under [CC BY 3.0 Unported](https://creativecommons.org/licenses/by/3.0/).

<img src="https://www.nibis.de/img/nlq-medienbildung.png" align="left" style="margin-right:20px">
<img src="https://kits.blog/wp-content/uploads/2021/03/kits_logo.svg" width=100px align="left" style="margin-right:20px">

[kits](https://kits.blog/) is a project platform hosted by a public institution for quality development in schools (Lower Saxony, Germany) and focusses on digital tools and media in language teaching.