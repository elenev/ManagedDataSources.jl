# ManagedDataSources.jl

A Julia package providing a unified abstraction layer for managing data sources across different locations and formats.

## Installation

```julia
using Pkg
Pkg.add(url="https://github.com/elenev/ManagedDataSources.jl")
```

Or for local development:

```julia
using Pkg
Pkg.develop(path="/path/to/ManagedDataSources.jl")
```

## Features

- **Data Locations**: Abstract away where data lives (local files, APIs, WRDS, FRED)
- **Data Formats**: Handle different file formats (CSV, JSON, fixed-width)
- **Data Sources**: Combine locations and formats for seamless data loading/saving
- **Linked Sources**: Cache remote data locally with automatic refresh support

## Usage

### Basic CSV File

```julia
using ManagedDataSources

# Define a local CSV source
loc = LocalDataLocation("data/myfile.csv")
fmt = CSVFormat()
ds = FormattedDataSource(loc, fmt)

# Load data
df = load(ds)

# Save data
save(ds, df)
```

### WRDS Data

```julia
using ManagedDataSources

# Define a WRDS table source
recipe = TableRecipe(
    dataset="crsp_a_treasuries",
    table="tfz_mth_rf",
    columns=["mcaldt", "kytreasnox", "tmytm"]
)
ds = DataSource(WRDSDataLocation(recipe))

# Load data
df = load(ds)
```

### WRDS with Custom Query

```julia
recipe = QueryRecipe("SELECT * FROM crsp.dsf WHERE date > '2020-01-01' LIMIT 1000")
ds = DataSource(WRDSDataLocation(recipe))
df = load(ds)
```

### FRED Data

```julia
using ManagedDataSources

# Define a FRED series source
ds = DataSource(FREDDataLocation("DGS10"))

# Load data (requires FRED_API_KEY environment variable)
df = load(ds)
```

### Linked Data Source (Remote + Local Cache)

```julia
using ManagedDataSources

# Define a linked source that caches WRDS data locally
recipe = TableRecipe(dataset="crsp_a_treasuries", table="tfz_mth_rf")
remote = DataSource(WRDSDataLocation(recipe))
local_cache = FormattedDataSource(LocalDataLocation("cache/treasury.csv"), CSVFormat())

linked = LinkedDataSource(remote, local_cache)

# Load from local cache
df = load(linked)

# Refresh from remote and update cache
df = load(linked; refresh=true)
```

## API Reference

### Data Locations

- `LocalDataLocation(filepath)` - Local file system
- `APIDataLocation(endpoint, [headers])` - HTTP endpoints
- `WRDSDataLocation(recipe)` - WRDS database
- `FREDDataLocation(series_id, [api_key])` - FRED API

### WRDS Recipes

- `TableRecipe(; dataset, table, columns=[], limit=100_000)` - Load a table
- `QueryRecipe(query)` - Execute custom SQL

### Data Formats

- `CSVFormat()` - CSV files
- `JSONFormat()` - JSON files
- `FixedWidthFormat(mapping)` - Fixed-width text files

### Data Sources

- `FormattedDataSource(location, format)` - Location + format combination
- `DataSource(location)` - Unformatted source (for WRDS/FRED)
- `LinkedDataSource(remote, local)` - Remote with local cache

### Functions

- `load(source; refresh=false)` - Load data from source
- `save(source, data)` - Save data to source

## License

MIT License - see [LICENSE](LICENSE) for details.
